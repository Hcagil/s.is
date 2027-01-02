part of 'chat_controllers.dart';

/// Keeps the on-phone store current: catch-up after offline or a killed app
/// (the change feed), and the full-history fill of a new phone. One per
/// account (rebuilt when the user id changes).
final storeSyncProvider = Provider<StoreSyncController>((ref) {
  ref.watch(currentUserIdProvider);
  return StoreSyncController(ref);
});

class StoreSyncController {
  StoreSyncController(this._ref);
  final Ref _ref;

  /// The cursor of a catch-up starts this far back, so a row that committed
  /// late is not skipped; rows are written by id, so a repeat is harmless.
  static const _overlap = Duration(seconds: 5);
  static const _feedPage = 500;
  static const _fillPage = 300;
  static const _gap = Duration(milliseconds: 250);
  static const _nilId = '00000000-0000-0000-0000-000000000000';
  bool _running = false;
  bool _again = false;

  /// The change feed could not be read in this pass (a refusal does not count).
  bool _lost = false;

  /// True when work on [store] must stop: the account or store changed, or a
  /// newer [run] asked for a fresh pass (the loops resume from stored state).
  bool _halted(MessageStore store) =>
      !_ref.mounted || _again || !identical(phoneStoreOf(_ref), store);

  void _note(Result<Object?> r) {
    if (r case Err(:final failure) when failure is! DeniedFailure) _lost = true;
  }

  /// Entry point for app start, resume and a Realtime reconnect. One pass at a
  /// time; a call during a pass makes it restart (catch-up first).
  Future<void> run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        final store = phoneStoreOf(_ref);
        if (store == null) return;
        await _once(store);
      } while (_again && _ref.mounted);
      // The pass may have stored readable text of locked messages: refresh the list previews from the phone (no network).
      if (_ref.mounted && _ref.exists(conversationListProvider)) {
        unawaited(
          _ref.read(conversationListProvider.notifier).unlockPreviews(),
        );
      }
    } catch (e, st) {
      log('$e', name: 'sis.store', error: e, stackTrace: st);
    } finally {
      _running = false;
    }
  }

  /// Ids of the member's chats, most recent first; null when the list cannot
  /// be read (offline): a pass then does nothing.
  Future<List<String>?> _chatIds() async {
    final r = await _ref.read(chatRepositoryProvider).conversations();
    return r is Ok<List<Conversation>> ? [for (final c in r.value) c.id] : null;
  }

  /// One pass: the change feed first (one round trip), then the chat list for
  /// the history fill.
  Future<void> _once(MessageStore store) async {
    if (_ref.read(sessionControllerProvider).value is! Allowed) return;
    final mark = _ref.read(catchUpMarkProvider);
    final start = mark.stamp();
    final began = DateTime.now();
    _lost = false;
    final ChangeCursor? cursor;
    try {
      cursor = await store.cursor();
    } catch (_) {
      // Unreadable position: behind, so the loop asks again.
      if (!_halted(store)) {
        _ref.read(behindProvider.notifier).report('sync', ok: false);
      }
      return;
    }
    var complete = false;
    try {
      complete = cursor == null
          ? await _startFeed(store)
          : await _applyChanges(store, cursor);
    } catch (e) {
      // A write failed: as a failed read, never out of run()'s loop.
      log('sync write failed: ${e.runtimeType}', name: 'sis.store');
      _lost = true;
    }
    // Told here, not at the end of the pass, so a long history fill holds no mark.
    // shortcut: a failed chat-id read or history fill is not told; it waits for the next pass.
    if (!_halted(store)) {
      _ref.read(behindProvider.notifier).report('sync', ok: !_lost);
      if (_lost) return;
    }
    // The feed was read to its end: locked reactions read before this pass began may now be opened (their older messages are open).
    if (complete && !_halted(store)) {
      mark.passDone(start);
      // Ballots of locked polls wait for the same moment.
      unawaited(_ref.read(lockedVotesProvider).sweep());
    }
    // Rows the notification saved that the server feed (read to its end) never confirmed: gone, hidden or never real.
    final inbox = _pushInboxOf(_ref);
    if (complete && cursor != null && !_halted(store) && inbox != null) {
      // A failed write ends only this step, never run()'s queued pass.
      try {
        await inbox.sweepPushInbox(began);
      } catch (e) {
        log('inbox sweep failed: ${e.runtimeType}', name: 'sis.store');
      }
    }
    if (_halted(store)) return;
    final ids = await _chatIds();
    if (ids == null || _halted(store)) return;
    try {
      await _backfill(store, ids);
    } catch (e) {
      log('history fill failed: ${e.runtimeType}', name: 'sis.store');
    }
  }

  /// A new phone: the feed starts at the newest change that exists now,
  /// taken BEFORE the history fill, so anything changing meanwhile is caught
  /// by the next pass.
  Future<bool> _startFeed(MessageStore store) async {
    final r = await _ref.read(chatRepositoryProvider).newestChange();
    _note(r);
    if (r is Ok<ChangeCursor?> && r.value != null && !_halted(store)) {
      await store.saveCursor(r.value!);
    }
    return r is Ok<ChangeCursor?> && !_halted(store);
  }

  /// Writes changed rows of the member's current chats; a legacy vanished row
  /// leaves the phone. The server (RLS) only returns rows of the member's own
  /// chats.
  /// Taken before each request whose rows are saved; null when it cannot be read: nothing is asked or saved.
  Future<DeleteStamp?> _stamp(MessageStore store) async {
    try {
      return await store.deleteStamp();
    } catch (_) {
      return null;
    }
  }

  static bool _after(ChangeCursor a, ChangeCursor b) =>
      a.updatedAt.isAfter(b.updatedAt) ||
      (a.updatedAt.isAtSameMomentAs(b.updatedAt) && a.id.compareTo(b.id) > 0);

  Future<List<Message>> _write(
    MessageStore store,
    List<Message> rows,
    DeleteStamp askedAt,
  ) async {
    final keep = <Message>[];
    final gone = <Message>[];
    for (final m in rows) {
      if (m.deletion == MessageDeletion.vanished) {
        gone.add(m);
      } else {
        keep.add(m);
      }
    }
    for (final m in gone) {
      _ref.read(messageOpenerProvider).forget(m.id);
    }
    if (gone.isEmpty && keep.isEmpty) return const [];
    final written = await _writePage(_ref, store, gone, keep, askedAt);
    // The list gets only the rows the store kept.
    return [
      for (final m in keep)
        if (written.contains(m.id)) m,
    ];
  }

  /// Removes the page's `vanished` rows as every road does (with the erase note).
  Future<void> _dropVanished(
    MessageStore store,
    List<Message> page,
    DeleteStamp askedAt,
  ) => _write(store, [
    for (final m in page)
      if (m.deletion == MessageDeletion.vanished) m,
  ], askedAt);

  /// Reads the change feed after [from] page by page and writes it; the saved
  /// cursor only moves forward, after each page is written. Returns true when
  /// the feed was read to its end.
  Future<bool> _applyChanges(MessageStore store, ChangeCursor from) async {
    var high = from;
    // The first page starts a few seconds back (late commits).
    var at = ChangeCursor(from.updatedAt.subtract(_overlap), _nilId);
    while (!_halted(store)) {
      final askedAt = await _stamp(store);
      // The round ends as failed and the position stays: the loop asks again.
      if (askedAt == null) _lost = true;
      if (askedAt == null || _halted(store)) return false;
      final r = await _ref
          .read(chatRepositoryProvider)
          .changesSince(at, limit: _feedPage);
      _note(r);
      if (r is! Ok<ChangePage> || _halted(store)) return false;
      final last = r.value.last;
      if (last == null) return true;
      final kept = await _write(store, r.value.messages, askedAt);
      // The list shows the new previews and unread counts at once, not after its own server read.
      // The store is one per account: another account's rows never reach the list.
      if (_ref.mounted &&
          identical(phoneStoreOf(_ref), store) &&
          _ref.exists(conversationListProvider)) {
        _ref.read(conversationListProvider.notifier).applyFromStore(kept);
      }
      if (_after(last, high) && !_halted(store)) {
        high = last;
        await store.saveCursor(high);
      }
      if (r.value.messages.length < _feedPage) return true;
      // A full page that ends where it was asked from would be asked forever.
      if (!_after(last, at)) {
        _lost = true;
        return false;
      }
      at = last;
    }
    return false;
  }

  /// The open chat comes first: waits (at most about 3 seconds) while it is
  /// still loading its first page.
  Future<void> _yieldToOpenChat() async {
    for (
      var i = 0;
      i < 10 &&
          _ref.read(openConversationProvider) != null &&
          _ref.read(messagesProvider).isLoading;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  /// The history fill, newest chats first, one chat at a time, one request at
  /// a time. Resumes from each chat's stored state.
  Future<void> _backfill(MessageStore store, List<String> ids) async {
    for (final id in ids) {
      if (_halted(store)) return;
      await _fillChat(store, id);
    }
  }

  /// Fills one chat: its newest page when the phone has none, then older pages
  /// of _fillPage rows until the first message is stored. Text and metadata
  /// only; media is never fetched here. A failed request stops this chat until
  /// the next pass.
  Future<void> _fillChat(MessageStore store, String id) async {
    var sync = await store.syncState(id);
    if (sync == null) {
      await _yieldToOpenChat();
      if (_halted(store)) return;
      final askedAt = await _stamp(store);
      if (askedAt == null) return;
      // Read before the request: only these may be dropped. A read that fails for good is empty, so nothing is.
      final asked = await store.messageIds(id);
      if (_halted(store)) return;
      final r = await _ref.read(chatRepositoryProvider).messages(id);
      if (r is! Ok<List<Message>> || _halted(store)) return;
      await _dropVanished(store, r.value, askedAt);
      await store.reconcilePage(
        id,
        [
          for (final m in r.value)
            if (m.deletion != MessageDeletion.vanished) m,
        ],
        asked: asked,
        askedAt: askedAt,
        reachedStart: sentCount(r.value) < messagePageSize,
      );
      sync = await store.syncState(id);
    }
    while (sync != null && !sync.complete && sync.contiguousFrom != null) {
      await _yieldToOpenChat();
      if (_halted(store)) return;
      final before = sync.contiguousFrom!;
      final olderAskedAt = await _stamp(store);
      if (olderAskedAt == null || _halted(store)) return;
      final r = await _ref
          .read(chatRepositoryProvider)
          .messagesBefore(id, before, limit: _fillPage);
      if (r is! Ok<List<Message>> || _halted(store)) return;
      // First: once contiguousFrom is lowered this page is not asked again.
      await _dropVanished(store, r.value, olderAskedAt);
      await store.extendOlder(
        id,
        [
          for (final m in r.value)
            if (m.deletion != MessageDeletion.vanished) m,
        ],
        askedAt: olderAskedAt,
        reachedStart: sentCount(r.value) < _fillPage,
      );
      sync = await store.syncState(id);
      // No progress (a whole page at one instant): stop rather than loop.
      final from = sync?.contiguousFrom;
      if (sync == null ||
          (!sync.complete && (from == null || !from.isBefore(before)))) {
        return;
      }
      await Future<void>.delayed(_gap);
    }
  }
}

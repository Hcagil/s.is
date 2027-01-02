part of 'chat_controllers.dart';

final messagesProvider =
    AsyncNotifierProvider<MessagesController, List<Message>>(
      MessagesController.new,
      retry: _never,
    );

/// True while an older page of the open conversation is being read: the
/// screen shows a small loader at the top of the list meanwhile.
final olderLoadingProvider = NotifierProvider<OlderLoading, bool>(
  OlderLoading.new,
);

class OlderLoading extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(openConversationProvider);
    return false;
  }

  void set(bool loading) => state = loading;
}

/// What a server read carries to the write of its answer: the store that gave the stamp, who asked, and the stamp (null: unreadable, the rows are not saved).
typedef _Ticket = ({MessageStore store, String? member, DeleteStamp? stamp});

/// Messages of the open conversation, oldest first.
///
/// The initial read and the Realtime stream are merged by message id.
/// Sending a text message (or a photo, since v0.9) is optimistic: a pending
/// bubble shows the moment [MessagesController.send] is called, before the
/// server has answered, and several sent in quick succession queue behind
/// one another so the server sees them -- and times them -- in the order
/// they were typed (see [MessagesController.send] and
/// [MessagesController._drain]). The server's own row then replaces the
/// pending bubble in place, whichever answer arrives first -- the POST
/// response or the Realtime echo of the same insert -- so the sender's own
/// message appears exactly once, never twice.

class MessagesController extends AsyncNotifier<List<Message>> {
  /// Whether the shown list is a [jumpToAround] snapshot rather than the
  /// live, newest window.
  bool _jumped = false;

  /// True while the member reads above the newest message: no row is added until [release].
  bool _reading = false;

  /// A retry fell while the list stood still: release() runs it.
  bool _retryOwed = false;

  /// Another member's message came while the history was loading and no mark went out since.
  bool _unmarked = false;

  void holdStill() {
    // Also while a rebuild is out: it then leaves the list as it stands.
    if (state.value?.isEmpty ?? true) return;
    final open = ref.read(openConversationProvider);
    if (open != null) ref.read(readingUpProvider.notifier).add(open);
    if (_jumped) return;
    _reading = true;
    _holdTimer?.cancel();
    _holdTimer = null;
    _held.clear(); // saved already: release() reads them in
  }

  /// The member stands at the newest message again: what came meanwhile is read in, without a hole.
  void release() {
    if (_jumped) return; // a window is not the newest yet
    // At the newest: what arrived meanwhile is read now.
    final open = ref.read(openConversationProvider);
    if (open != null &&
        ref.read(readingUpProvider).contains(open) &&
        ref.read(appVisibleProvider)) {
      ref.read(readingUpProvider.notifier).remove(open);
      ref.read(conversationListProvider.notifier).markRead(open);
    }
    if (!_reading) return;
    _reading = false;
    if (_retryOwed) {
      _retryOwed = false;
      ref.invalidateSelf();
    } else {
      verifyNewest(force: true, markSeen: false);
    }
  }

  /// One per server read of the newest page now in flight: the rows this phone
  /// stored since it was asked, by id (see [_sinceAsked]).
  final _landed = <Map<String, Message>>[];

  /// Ids the member deleted for themselves: no answer may show them again (a refused delete takes the id out).
  final _hidden =
      <String, String?>{}; // message id -> the member who deleted it

  bool _isHidden(String id) => _hidden.containsKey(id) && _hidden[id] == _me;

  /// True while [jumpToAround] has replaced the shown list with an old
  /// window; false once live (including before any jump at all).
  bool get isJumped => _jumped;

  /// Set by [returnToLive]: the next build carries nothing over from the
  /// jumped window (it is not contiguous with the live page).
  bool _fromJump = false;

  /// The anchor id of the most recent [jumpToAround] call -- an answer for
  /// any earlier one is dropped, even if it arrives later.
  String? _requestedAnchorId;

  /// The conversation the current state belongs to. Riverpod 3 always carries
  /// the previous value into a reload, so a rebuild for a different chat would
  /// otherwise answer `.value` with the chat just left.
  String? _stateFor;

  /// Bumped by every build: an answer that started under an older build is
  /// dropped.
  int _epoch = 0;

  /// Bumped when a chat is opened anew (also by another member): an older jump answer is then dropped.
  int _opened = 0;

  /// True once the oldest message of the conversation is loaded (a read that
  /// came back shorter than [messagePageSize]).
  bool _noOlder = false;
  bool _loadingOlder = false;
  bool _loadingNewer = false;

  /// Stored "not known" rows already asked from the server again.
  final _rejudged = <String>{};

  /// Set while the server has not yet answered whether rows are missing: the newest row the shown list surely reaches without a hole.
  DateTime? _gapAfter;

  /// Another member's live rows waiting for that answer, by id.
  final _held = <String, Message>{};

  /// Runs from the first of them: after 5 s without an answer they show.
  Timer? _holdTimer;

  /// The 5 s passed: further rows stand at once until the answer.
  bool _holdOver = false;

  static DateTime? _newest(List<Message>? list) =>
      list?.where((m) => !m.isPending).lastOrNull?.createdAt;

  void _endGap() {
    _gapAfter = null;
    _holdOver = false;
    _held.clear();
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  void _hold(Message message) {
    if (_reading) return; // saved already: release() reads it in
    _held[message.id] = message;
    // No read is out (the last one failed): ask again, so the row is not left above a hole.
    if (_landed.isEmpty) verifyNewest(force: true);
    if (_holdOver) {
      _release();
    } else {
      _holdTimer ??= Timer(const Duration(seconds: 5), _release);
    }
  }

  /// [list] with the waiting rows it lacks, in order; [list] itself when none.
  List<Message> _withHeld(List<Message> list) {
    final ids = {for (final m in list) m.id};
    final added = [
      for (final m in _held.values)
        if (!ids.contains(m.id) &&
            m.deletion != MessageDeletion.vanished &&
            !_isHidden(m.id))
          m,
    ];
    if (added.isEmpty) return list;
    return [...list, ...added]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// No answer in time: the waiting rows are added below what stands. The mark stays, so the next answer fills in above them.
  void _release() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (!ref.mounted || state.hasError) return;
    _holdOver = true;
    final current = state.value ?? const <Message>[];
    _gapAfter ??= _newest(current);
    final next = _withHeld(current);
    _held.clear();
    if (!identical(next, current)) state = AsyncData(next);
  }

  List<Message>? _unbroken(List<Message>? list) {
    final after = _gapAfter;
    if (after == null || list == null) return list;
    return [
      for (final m in list)
        if (m.isPending || !m.createdAt.isAfter(after)) m,
    ];
  }

  int _catchUpRetries = 0;
  static const _maxCatchUpRetries = 5;
  DateTime _verifiedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// The live list shown just before the first [jumpToAround] of a jump run:
  /// [returnToLive] shows it at once, without waiting for the network.
  List<Message>? _liveBeforeJump;

  /// Photo messages whose preview was already asked for in this build, so a
  /// message that has none is not asked again and again.
  final _previewAsked = <String>{};

  /// Whether scrolling up may still find older messages.
  bool get hasOlder => !_noOlder;

  /// The newest messages of chats left this run, shown at once when one is
  /// opened again while the read is out. Cleared on an account change.
  final _memory = <String, List<Message>>{};
  String? _memoryOwner;

  void _remember(String id, List<Message>? list) {
    if (list == null) return;
    final kept = [
      for (final m in list)
        if (!m.isPending) m,
    ];
    _memory.remove(id);
    if (kept.isEmpty) return;
    // Only the newest page is kept: that is what the next open reads first.
    _memory[id] = kept.length > messagePageSize
        ? kept.sublist(kept.length - messagePageSize)
        : kept;
    if (_memory.length > 8) _memory.remove(_memory.keys.first);
  }

  /// Deletes per chat on this phone, for [_ownAnswer].
  final _deletes = <String, int>{};

  /// Taken BEFORE an own edit, photo or forward is sent. The returned call saves the answer; false (nothing saved, show nothing) when another member is in or [chat] was deleted meanwhile. An unreadable stamp saves without it: this may be the only copy of the text.
  bool Function(Message) _ownAnswer(String chat) {
    final member = ref.read(currentUserIdProvider);
    final deletes = _deletes[chat] ?? 0;
    final store = phoneStoreOf(ref);
    final asked = store == null ? null : _stamp(store);
    return (row) {
      if (!ref.mounted ||
          member != ref.read(currentUserIdProvider) ||
          deletes != (_deletes[chat] ?? 0)) {
        return false;
      }
      if (asked == null) {
        _persist([row]);
      } else {
        unawaited(
          asked.then((t) {
            if (!ref.mounted || member != ref.read(currentUserIdProvider)) {
              return;
            }
            _persist([row], ticket: t.stamp == null ? null : t);
          }),
        );
      }
      return true;
    };
  }

  /// A chat the member deleted keeps nothing of this run: not its remembered page, and no late jump into it.
  void forgetChat(String conversationId) {
    _deletes[conversationId] = (_deletes[conversationId] ?? 0) + 1;
    _memory.remove(conversationId);
    if (_stateFor == conversationId) _stateFor = null;
  }

  @override
  Future<List<Message>> build() async {
    final owner = ref.watch(currentUserIdProvider);
    if (owner != _memoryOwner) {
      _memory.clear();
      _rejudged.clear();
      _memoryOwner = owner;
      _stateFor = null;
    }
    final wasJumped = _jumped;
    _jumped = false;
    _reading = false;
    _retryOwed = false;
    final conversationId = ref.watch(openConversationProvider);
    if (_stateFor != conversationId) {
      _opened++;
      // Back in a chat he was reading further up in: its list stands still.
      _reading = ref.read(readingUpProvider).contains(conversationId);
      final left = _stateFor;
      if (left != null && !wasJumped) _remember(left, _unbroken(state.value));
      _endGap(); // it belonged to the chat left
      _stateFor = conversationId;
      _catchUpRetries = 0; // a new chat open starts its own count
      // Launder the carried value, as ConversationListController.build does:
      // the AsyncData is replaced by AsyncLoading before the first await, so
      // only a loading state is ever observed -- never the last chat's
      // messages. What it holds is this chat's own remembered list (empty
      // when none), which the screen shows while the read is out. (A
      // same-chat catchUp keeps its value on purpose.)
      state = AsyncData(_memory[conversationId] ?? const <Message>[]);
      state = const AsyncLoading();
    }
    if (conversationId == null) return const [];
    _epoch++;
    if (_loadingOlder) {
      // The page in flight belongs to the replaced build, which will not clear
      // the loader; a provider may not be written during build, so a turn later.
      Future.microtask(() {
        if (ref.mounted) ref.read(olderLoadingProvider.notifier).set(false);
      });
    }
    _loadingOlder = false;
    _loadingNewer = false;
    _liveBeforeJump = null;
    _noOlder = false;
    _previewAsked.clear();
    // What this chat already shows (its remembered newest page, or what a
    // catch-up rebuild keeps): previews and older rows outlive the new read.
    final fromJump = wasJumped || _fromJump;
    _fromJump = false;
    // A jumped window is not contiguous with the live page: none of it is
    // carried over (its previews are read again).
    final shownBefore = fromJump
        ? const <Message>[]
        : (_unbroken(state.value) ?? const <Message>[]);
    // In the same chat the mark and the waiting rows go on through a rebuild.
    ref.onDispose(() {
      _holdTimer?.cancel();
      _holdTimer = null;
    });
    _held.values.toList().forEach(_hold);

    final repo = ref.read(chatRepositoryProvider);
    final buffered = <Message>[..._held.values];
    var loaded = false;
    _unmarked = false;
    StreamSubscription<Message>? sub;
    ref.onDispose(() => unawaited(sub?.cancel()));
    // True while THIS build is current: ref.mounted stays true for a build
    // already replaced by a newer one (a chat switch), onDispose fires for both.
    var alive = true;
    ref.onDispose(() => alive = false);
    void onMessage(Message message) {
      // Strictly this chat's: a row for another conversation is never shown.
      if (message.conversationId != conversationId) return;
      _persist([message]);
      if (!loaded) {
        buffered.add(message);
        if (!message.isDeleted &&
            message.editedAt == null &&
            !message.isFrom(_me ?? '')) {
          _unmarked = true;
        }
        // Another member's new row also shows after 5 s without an answer.
        if (_held.containsKey(message.id)) {
          _held[message.id] = message;
        } else if (!message.isDeleted &&
            message.editedAt == null &&
            !message.isFrom(_me ?? '')) {
          final newest = _newest(state.value);
          if (newest == null || message.createdAt.isAfter(newest)) {
            _hold(message);
          }
        }
        return;
      }
      if (message.isDeleted) {
        _deleted(message);
        return;
      }
      // An admin reply changes after it is sent (a confirmation card is answered): same in-place replacement as an edit.
      if (message.editedAt != null ||
          (message.adminMsg != null &&
              (state.value?.any((m) => m.id == message.id) ?? false))) {
        _edited(message);
        return;
      }
      _append(message);
      // Seen means read; tell the server so the count stays zero. One that
      // lands unseen is marked by the resume catch-up or when uncovered.
      if (!message.isFrom(_me ?? '') && chatSeen(ref, conversationId)) {
        ref.read(conversationListProvider.notifier).markRead(conversationId);
      }
    }

    // Pending sends: queued, in flight, or waiting out a network retry in
    // SendQueueController, which lives independently of this screen. This
    // conversation's list starts with whatever it already holds (below) and
    // is kept current as the queue changes -- see _onQueueChanged -- so a
    // chat reopened mid-send, or opened for the first time while offline
    // sends are still queued, shows them rather than dropping them.
    ref.listen(
      sendQueueProvider.select((m) => m[conversationId] ?? const <Message>[]),
      _onQueueChanged,
    );

    // The join and the read run together, so opening costs the longer of the
    // two, not both. The stream is listened to the moment the join answers;
    // whatever it delivers before the read lands is buffered and merged by
    // id. The read may have been answered before the join took effect on the
    // server, so _verify reads once more after the first paint.
    final joining = repo.incoming(conversationId).then((opened) {
      if (opened case Ok(:final value)) {
        if (alive && ref.mounted) {
          sub = value.listen(onMessage);
        } else {
          unawaited(value.listen((_) {}).cancel());
        }
      }
      return opened;
    });
    // What the join answered, once it has (null while it is still out).
    Result<Stream<Message>>? joinAnswer;
    joining.then((j) => joinAnswer = j).ignore();
    // A join still out when this build ends (the chat closed or was rebuilt) is cancelled: no timer outlives it and no channel is left subscribed with nobody listening.
    final cancelJoin = ref.read(cancelPendingJoinProvider);
    ref.onDispose(() {
      if (joinAnswer == null) cancelJoin(conversationId);
    });
    // The stored newest page shows first (only when this chat shows nothing
    // yet), so a cold open is not blank; the server read follows it.
    var stored = const <Message>[];
    final store = shownBefore.isEmpty ? phoneStoreOf(ref) : null;
    final asker = store is BusyAwareStore ? store as BusyAwareStore : null;
    var busy = false;
    // [rows] plus the lines a notification saved for this chat; read again once a busy store answers.
    Future<List<Message>> withSaved(List<Message> rows) async {
      var all = rows;
      // Text the notification saved while the app was closed (push_inbox) follows the stored rows, so the first frame already shows it.
      final inbox = _pushInboxOf(ref);
      if (inbox != null) {
        final saved = [
          for (final m in await inbox.pushInbox())
            if (m.conversationId == conversationId &&
                !all.any((s) => s.id == m.id))
              m,
        ];
        if (saved.isNotEmpty) {
          all = [...all, ...saved];
          StartupMarks.mark('chat-push-rows');
        }
      }
      // Plain pushes saved while the app was closed follow too (the same
      // line is never shown twice).
      final owner = ref.read(currentUserIdProvider);
      if (owner != null) {
        final pending = [
          for (final m in await _pendingLines(ref, owner, {
            for (final s in all) s.id,
          }))
            if (m.conversationId == conversationId) m,
        ];
        if (pending.isNotEmpty) {
          all = [...all, ...pending];
          StartupMarks.mark('chat-push-rows');
        }
      }
      return all;
    }

    if (store != null) {
      final first = asker == null
          ? await store.newest(conversationId, limit: messagePageSize)
          : await asker.newestUnlessBusy(
              conversationId,
              limit: messagePageSize,
            );
      busy = first == null;
      stored = await withSaved(first ?? const <Message>[]);
      if (alive && ref.mounted && stored.isNotEmpty) {
        final queued = ref.read(sendQueueProvider)[conversationId] ?? const [];
        state = AsyncData([
          ...stored,
          for (final p in queued)
            if (!stored.any((m) => m.id == p.id)) p,
        ]);
      }
    }
    // The read alone decides the first paint: a join still out (a cold start, up to its 15 s timeout) must not hold the newest rows back. It is handled after the paint, below.
    final askStore = phoneStoreOf(ref);
    // Read after the stored page is up (it never waits for this) and before the request goes out: only these rows may be dropped by its answer. A busy read retries inside the store first; one that fails for good answers empty, so nothing is dropped.
    // The delete stamp is read beside it, not after: on a busy store that never opened, each read in a row pays a whole failed open before the request can leave.
    // Without a store nothing here is awaited: a row about to be sent must be on screen no later than before.
    final Set<String> asked;
    final _Ticket? ticket;
    if (askStore == null) {
      asked = const {};
      ticket = null;
    } else {
      final ids = askStore.messageIds(conversationId);
      final stamp = _stamp(askStore);
      asked = await ids;
      ticket = await stamp;
    }
    if (!alive) return const [];
    final landed = <String, Message>{};
    _landed.add(landed);
    ref.onDispose(() => _landed.remove(landed));
    final read = await repo.messages(conversationId);
    final joined = joinAnswer;
    if (!alive) return const []; // replaced or closed mid-open: drop it all
    // A catch-up that cannot reach the server (resume while offline) keeps
    // the list on screen and tries again a little later; only a first open,
    // with nothing to show, is an error. A refusal is never retried.
    // A refusal from either side wins.
    final failed = switch ((joined, read)) {
      (Err(failure: final DeniedFailure denied), _) => denied,
      (_, Err(failure: final DeniedFailure denied)) => denied,
      (Err(:final failure), _) => failure,
      (_, Err(:final failure)) => failure,
      _ => null,
    };
    if (failed != null) {
      // A busy store has not said what it holds: ask again, with growing pauses, before the chat is called empty.
      var pause = const Duration(milliseconds: 250);
      while (busy && failed is! DeniedFailure) {
        await Future<void>.delayed(pause);
        if (!alive) return const [];
        final rows = await asker!.newestUnlessBusy(
          conversationId,
          limit: messagePageSize,
        );
        if (!alive) return const [];
        if (rows != null) {
          busy = false;
          stored = await withSaved(rows);
          if (!alive) return const [];
        }
        pause *= 2;
        if (pause > const Duration(seconds: 2)) {
          pause = const Duration(seconds: 2);
        }
      }
      // Offline: what is stored and what waits to be sent count as something
      // to show.
      final shown = shownBefore.isNotEmpty ? shownBefore : stored;
      // What stands stays, also a row shown below the mark; the question stays open.
      final kept = [
        ...shown,
        for (final m in state.value ?? const <Message>[])
          if (m.conversationId == conversationId &&
              !m.isPending &&
              !shown.any((s) => s.id == m.id))
            m,
      ];
      final offline = [
        ...kept,
        for (final p
            in ref.read(sendQueueProvider)[conversationId] ?? const <Message>[])
          if (!kept.any((m) => m.id == p.id)) p,
      ];
      if (_held.isNotEmpty) _gapAfter ??= _newest(shown);
      if (failed is DeniedFailure || offline.isEmpty) throw failed;
      // A few quick tries, then a slow one; never the error page over messages.
      final quick = _catchUpRetries < _maxCatchUpRetries;
      if (quick) _catchUpRetries++;
      // Cancelled with the build: no timer outlives the chat.
      final retry = Timer(Duration(seconds: quick ? 5 : 30), () {
        if (alive && ref.mounted) {
          if (_reading) {
            _retryOwed = true;
          } else {
            ref.invalidateSelf();
          }
        }
      });
      ref.onDispose(retry.cancel);
      return offline;
    }
    // Only a confirmed JOIN clears the count: a good read must not, or a join that keeps timing out would retry forever.
    if (joined is Ok) _catchUpRetries = 0;
    if (joined == null) {
      // The join answers after the paint: a row sent before it took effect is read in at once; a refused join retries as a failed open does.
      unawaited(
        joining.then((j) {
          if (!alive || !ref.mounted) return;
          if (j is Ok) {
            _catchUpRetries = 0;
            unawaited(
              _verify(
                conversationId,
                () => alive,
              ).then((_) => _fillPreviews(conversationId, () => alive)),
            );
          } else if (j is Err<Stream<Message>> &&
              j.failure is! DeniedFailure &&
              _catchUpRetries < _maxCatchUpRetries) {
            _catchUpRetries++;
            // Cancelled with the build: no timer outlives the chat.
            final retry = Timer(const Duration(seconds: 5), () {
              if (alive && ref.mounted) {
                if (_reading) {
                  _retryOwed = true;
                } else {
                  ref.invalidateSelf();
                }
              }
            });
            ref.onDispose(retry.cancel);
          }
        }),
      );
    }

    // The read answered Ok here (a failure returned or threw above).
    final answered = (read as Ok<List<Message>>).value;
    final later = <Message>[];
    if (askStore != null) {
      final answeredIds = {for (final m in answered) m.id};
      bool isLater(String id) =>
          !asked.contains(id) &&
          !answeredIds.contains(id) &&
          !landed.containsKey(id);
      // Rows stored since the question (change feed, notification) must show with the answer, with no hole down to it: read page by page until the answer is reached (an empty answer: until a page holds nothing new). The usual open reads one page.
      var before = DateTime.utc(9999);
      while (true) {
        final batch = await askStore.older(
          conversationId,
          before,
          limit: messagePageSize,
        );
        later.addAll(batch.where((m) => isLater(m.id)));
        if (batch.length < messagePageSize) break;
        if (answered.isEmpty
            ? batch.every((m) => asked.contains(m.id))
            : !batch.first.createdAt.isAfter(answered.last.createdAt)) {
          break;
        }
        before = batch.first.createdAt;
      }
      if (!alive) return const [];
    }
    _landed.remove(landed);
    // Scrolled up while this read was out: the list stays as it stands, release() reads the rest in.
    if (_reading && shownBefore.isNotEmpty) {
      loaded = true;
      // What changed on a shown row while the read was out shows at once.
      final changed = {for (final m in buffered) m.id: m};
      return [
        for (final m in state.value ?? shownBefore)
          changed[m.id] == null ? m : _keepText(m, changed[m.id]!),
      ];
    }
    final value = _sinceAsked(conversationId, [
      ...later,
      ...landed.values,
    ], answered);
    loaded = true;
    _endGap();
    final known = {
      for (final m in shownBefore)
        if (m.attachmentPreview != null) m.id: m.attachmentPreview!,
    };
    final merged = [
      for (final m in value)
        m.attachmentPreview == null && known[m.id] != null
            ? m.withPreview(known[m.id])
            : m,
    ];
    _noOlder = sentCount(answered) < messagePageSize;
    // Older rows already loaded stay (a scroll position deep in history
    // must not be cut off by a catch-up) -- but only when the new page
    // reaches back to them, so the history never has a gap: the oldest row the
    // server answered was shown before the read began. A waiting message of
    // one's own, or a row that landed during the read, proves nothing.
    final inPage = {for (final m in value) m.id};
    if (answered.isNotEmpty &&
        shownBefore.any((m) => !m.isPending && m.id == answered.first.id)) {
      merged.addAll([
        for (final m in shownBefore)
          if (!m.isPending &&
              !inPage.contains(m.id) &&
              m.createdAt.isBefore(value.first.createdAt))
            m,
      ]);
    }
    for (final message in buffered) {
      if (message.conversationId != conversationId) continue;
      final i = merged.indexWhere((m) => m.id == message.id);
      if (i < 0) {
        // An edit or delete of a row older than the page is not for this
        // list: ignored, never added out of place.
        if (value.isNotEmpty &&
            message.createdAt.isBefore(value.first.createdAt)) {
          continue;
        }
        merged.add(message);
      } else if (message.isDeleted || message.editedAt != null) {
        merged[i] = message;
      }
    }
    merged.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    // Vanished before this screen opened: as if never sent. One that
    // vanishes while open stays long enough to animate away.
    final shown = [
      for (final m in merged)
        if (m.deletion != MessageDeletion.vanished && !_isHidden(m.id)) m,
    ];
    // The server page is the truth: written to the phone in one transaction,
    // stored rows it no longer returns are dropped. Rows that landed live
    // meanwhile (merged above) are part of the page, so they are kept.
    if (ticket != null && ticket.stamp != null) {
      storeWrite(
        ticket.store.reconcilePage(
          conversationId,
          [
            for (final m in shown)
              if (value.isNotEmpty &&
                  !m.createdAt.isBefore(value.first.createdAt))
                m,
          ],
          asked: asked,
          reachedStart: sentCount(answered) < messagePageSize,
          askedAt: ticket.stamp,
        ),
      );
    }
    final pending = ref.read(sendQueueProvider)[conversationId] ?? const [];
    // A later turn, so the list below is already the state when it runs.
    // Previews (one batched read) start at once, beside the verify read;
    // verify may add rows, so they are looked at again after it.
    unawaited(
      Future(() {
        unawaited(_fillPreviews(conversationId, () => alive));
        // The history is on screen now: what came while it loaded is read.
        if (_unmarked && alive && chatSeen(ref, conversationId)) {
          unawaited(
            ref
                .read(conversationListProvider.notifier)
                .markRead(conversationId),
          );
        }
        // The first answer is in: rows are only missing here if the join is still out, and its own read above asks then.
        return _verify(
          conversationId,
          () => alive,
          mayMiss: false,
        ).then((_) => _fillPreviews(conversationId, () => alive));
      }),
    );
    // My own photos still in the air (not in the send queue, which holds
    // text only) stay across this re-read, e.g. the one returnToLive
    // starts; a stored copy of one that already landed replaces it.
    final photos = [
      for (final m in state.value ?? const <Message>[])
        if (m.conversationId == conversationId &&
            m.localImage != null &&
            m.attachmentPath == null &&
            !m.sending &&
            !shown.any((s) => s.id == m.id || m.isPendingOf(s)))
          m,
    ];
    return [
      ...shown,
      for (final p in pending)
        if (!shown.any((m) => m.id == p.id)) p,
      ...photos,
    ];
  }

  /// Taken before a server read whose rows are saved; null when it cannot be
  /// read: then the rows are shown, not saved. Asked only when there is a
  /// store, so a phone without one gains no wait.
  Future<_Ticket> _stamp(MessageStore store) async {
    final member = ref.read(currentUserIdProvider);
    try {
      return (store: store, member: member, stamp: await store.deleteStamp());
    } catch (_) {
      return (store: store, member: member, stamp: null);
    }
  }

  /// Writes [list] to the on-phone store (best effort, fire and forget). A
  /// legacy `vanished` row leaves the store; a pending send is skipped by it.
  /// [ticket]: the rows answer a server read; they go only to the store that
  /// gave its stamp, and without a stamp they are not saved.
  void _persist(Iterable<Message> list, {_Ticket? ticket}) {
    if (!ref.mounted) return; // chat closed while a write was in flight
    // An answer another member asked for is dropped, for every caller.
    if (ticket != null && ticket.member != ref.read(currentUserIdProvider)) {
      return;
    }
    for (final landed in _landed) {
      for (final m in list) {
        final had = landed[m.id];
        if (!m.isPending && (had == null || !had.isDeleted || m.isDeleted)) {
          landed[m.id] = m;
        }
      }
    }
    final store = ticket?.store ?? phoneStoreOf(ref);
    if (store == null) return;
    final keep = <Message>[];
    final gone = <Message>[];
    for (final m in list) {
      if (_isHidden(m.id)) continue;
      if (m.deletion == MessageDeletion.vanished) {
        gone.add(m);
      } else {
        keep.add(m);
      }
    }
    // No stamp: the rows are not saved; the vanished ones still go.
    if (ticket != null && ticket.stamp == null) keep.clear();
    if (gone.isNotEmpty || keep.isNotEmpty) {
      storeWrite(_writePage(ref, store, gone, keep, ticket?.stamp));
    }
  }

  /// Rows stored with a "not known" mark hold no text, and the list of waiting rows ends with the app: the server is asked for exactly these rows again, and they are judged as they come.
  Future<void> _judgeStored(String conversationId, List<Message> rows) async {
    final marked = [
      for (final m in rows)
        if (isNotKnownSeal(m.sealed) && _rejudged.add(m.id)) m,
    ];
    // The member these rows belong to: an answer that arrives after a switch is dropped.
    if (!ref.mounted) return;
    final owner = ref.read(currentUserIdProvider);
    final store = phoneStoreOf(ref);
    final ticket = store == null ? null : await _stamp(store);
    if (!ref.mounted || ref.read(currentUserIdProvider) != owner) return;
    while (marked.isNotEmpty && ref.mounted) {
      final anchor = marked.last;
      final result = await ref
          .read(chatRepositoryProvider)
          .messagesAround(conversationId, anchor);
      if (!ref.mounted || ref.read(currentUserIdProvider) != owner) return;
      if (result is! Ok<List<Message>>) {
        // Offline or refused: asked again the next time they are read.
        _rejudged.removeAll([for (final m in marked) m.id]);
        return;
      }
      final ids = {for (final m in marked) m.id};
      final answer = {
        for (final m in result.value)
          if (ids.contains(m.id) && !_isHidden(m.id)) m.id: m,
      };
      // Only a row still shown as "not known" and not deleted is replaced: a delete or edit that came during the request stands.
      final waiting = {
        for (final m in state.value ?? const <Message>[])
          if (isNotKnownSeal(m.sealed) && !m.isDeleted) m.id,
      };
      final usable = {
        for (final id in answer.keys)
          if (waiting.contains(id)) id: answer[id]!,
      };
      // Dropped answers are free to be asked again when read.
      _rejudged.removeAll(answer.keys.where((id) => !usable.containsKey(id)));
      _persist(usable.values, ticket: ticket);
      // Not saved: asked again at the next read.
      if (ticket?.stamp == null) _rejudged.removeAll(usable.keys);
      final now = state.value;
      if (now != null && now.any((m) => usable.containsKey(m.id))) {
        state = AsyncData([for (final m in now) usable[m.id] ?? m]);
      }
      // Still not known (the store was busy again): asked at the next read.
      for (final m in usable.values) {
        if (isNotKnownSeal(m.sealed)) _rejudged.remove(m.id);
      }
      marked.removeWhere((m) => m.id == anchor.id || answer.containsKey(m.id));
    }
  }

  /// An older page, from the phone, when it provably holds it: no gap between
  /// [oldest] and the page (the chat's contiguous block reaches [oldest]), and
  /// the page is full or the chat's first message is stored. Null means the
  /// server must be asked. `end` is true when nothing older exists.
  Future<({List<Message> rows, bool end})?> _storedOlder(
    String conversationId,
    Message oldest,
  ) async {
    final store = phoneStoreOf(ref);
    if (store == null) return null;
    final sync = await store.syncState(conversationId);
    final from = sync?.contiguousFrom;
    if (sync == null || from == null || from.isAfter(oldest.createdAt)) {
      return null;
    }
    final rows = await store.older(
      conversationId,
      oldest.createdAt,
      limit: messagePageSize,
    );
    if (rows.length >= messagePageSize) {
      return rows.first.createdAt.isBefore(from)
          ? null
          : (rows: rows, end: false);
    }
    return sync.complete ? (rows: rows, end: true) : null;
  }

  /// The window around [anchor] from the phone, when every row of it lies in
  /// the chat's contiguous block; null means the server must be asked.
  Future<List<Message>?> _storedAround(
    String conversationId,
    Message anchor,
  ) async {
    final store = phoneStoreOf(ref);
    if (store == null) return null;
    final sync = await store.syncState(conversationId);
    final from = sync?.contiguousFrom;
    final to = sync?.newestAt;
    if (from == null || to == null) return null;
    const each = 50;
    final rows = await store.around(conversationId, anchor.id, each: each);
    if (rows.isEmpty ||
        rows.first.createdAt.isBefore(from) ||
        rows.last.createdAt.isAfter(to)) {
      return null;
    }
    // A window cut short at contiguousFrom is not covered unless the chat starts there.
    if (!sync!.complete && rows.indexWhere((m) => m.id == anchor.id) < each) {
      return null;
    }
    return rows;
  }

  /// A read mark of the open chat failed: the chat is caught up first, so the server's "now" covers only what is on the screen, then marked.
  Future<void> markAgain() async {
    final id = ref.read(openConversationProvider);
    bool due() {
      if (!ref.mounted || id == null) return false;
      final behind = ref.read(behindProvider);
      return behind.contains('read') &&
          !behind.contains('list') &&
          !_jumped &&
          !_reading &&
          !state.isLoading &&
          !state.hasError &&
          chatSeen(ref, id);
    }

    if (!due()) return;
    await _verify(id!, () => ref.mounted, markSeen: false);
    // A gap still open: the catch-up did not come through.
    if (!due() || _gapAfter != null) return;
    await ref.read(conversationListProvider.notifier).markRead(id);
  }

  /// The app is visible again after being backgrounded (or a notification
  /// for this chat was tapped): Realtime died meanwhile and nothing sent
  /// since was delivered, so read the chat again with a fresh subscription
  /// -- build()'s own read, with a fresh subscription. Not while a build is
  /// loading (it is fresh) or a search jump is on screen.
  void catchUp() {
    if (_jumped || _reading || state.isLoading) return;
    ref.invalidateSelf();
  }

  /// The member is back at the newest message: a Realtime row missed while the
  /// connection was down (no resume event) is read in by _verify. At most once
  /// per 20 s, never on a search window, never while a build is loading.
  /// [force] (a Realtime re-join, a foreground push) skips the 20 s limit and also reads an empty chat.
  void verifyNewest({bool force = false, bool markSeen = true}) {
    final conversationId = ref.read(openConversationProvider);
    if (conversationId == null ||
        _jumped ||
        _reading ||
        state.isLoading ||
        state.hasError ||
        (state.value == null || (state.value!.isEmpty && !force))) {
      return;
    }
    final now = DateTime.now();
    if (!force && now.difference(_verifiedAt) < const Duration(seconds: 20)) {
      return;
    }
    _verifiedAt = now;
    final epoch = _epoch;
    bool alive() => ref.mounted && epoch == _epoch;
    unawaited(
      _verify(
        conversationId,
        alive,
        markSeen: markSeen,
      ).then((_) => _fillPreviews(conversationId, alive)),
    );
  }

  /// The first read leaves photo previews out so the first paint never waits
  /// on them; one batched read (the photo messages without one, at most a
  /// page) brings them in right after. One request rather than one per
  /// bubble: a single round trip, and the rows are known already. A failure is
  /// silent -- the photo itself still loads and replaces the blur.
  Future<void> _fillPreviews(
    String conversationId,
    bool Function() alive,
  ) async {
    if (!alive() || !ref.mounted) return;
    final current = state.value;
    if (current == null) return;
    final ids = [
      for (final m in current)
        if (m.isPhoto &&
            m.attachmentPath != null &&
            // A locked photo's preview is in the message; the server has none to give.
            AttachmentRef.parse(m.attachmentPath!).key == null &&
            m.attachmentPreview == null &&
            _previewAsked.add(m.id))
          m.id,
    ];
    if (ids.isEmpty) return;
    final result = await ref
        .read(chatRepositoryProvider)
        .attachmentPreviews(ids);
    if (!alive() || !ref.mounted) return;
    if (ref.read(openConversationProvider) != conversationId) return;
    final now = state.value;
    if (result is! Ok<Map<String, Uint8List>> || now == null) return;
    final found = result.value;
    if (found.isEmpty) return;
    state = AsyncData([
      for (final m in now)
        m.attachmentPreview == null && found[m.id] != null
            ? m.withPreview(found[m.id])
            : m,
    ]);
  }

  /// Reads the page before the oldest shown message and puts it above, by id.
  /// The screen lists newest-first from the bottom, so rows added past the top
  /// do not move what the member is looking at. Reuses
  /// [ChatRepository.messagesAround] (the oldest shown message as anchor; its
  /// newer half is already shown and is dropped by id). One read at a time;
  /// an answer for a chat that was left or rebuilt meanwhile is dropped, and
  /// a failure is silent -- the next scroll tries again.
  Future<void> loadOlder() async {
    final conversationId = ref.read(openConversationProvider);
    final current = state.value;
    if (conversationId == null ||
        current == null ||
        state.isLoading ||
        _noOlder ||
        _loadingOlder) {
      return;
    }
    final oldest = current.where((m) => !m.isPending).firstOrNull;
    if (oldest == null) return;
    final epoch = _epoch;
    final member = ref.read(currentUserIdProvider);
    _loadingOlder = true;
    ref.read(olderLoadingProvider.notifier).set(true);
    // The phone answers when it provably holds the page (no gap); else the
    // server. The stamp is read beside it, for that case.
    final store = phoneStoreOf(ref);
    final stamp = store == null ? null : _stamp(store);
    final local = await _storedOlder(conversationId, oldest);
    if (local != null) {
      unawaited(_judgeStored(conversationId, local.rows));
    }
    final ticket = local != null || stamp == null ? null : await stamp;
    if (!ref.mounted || epoch != _epoch) return;
    final Result<List<Message>> result = local != null
        ? Ok(local.rows)
        : await ref
              .read(chatRepositoryProvider)
              .messagesAround(conversationId, oldest);
    if (!ref.mounted) return;
    // Rebuilt meanwhile (the new build owns this), or another member now.
    if (epoch != _epoch || ref.read(currentUserIdProvider) != member) return;
    if (local == null && result is Ok<List<Message>>) {
      _persist(result.value, ticket: ticket);
      if (ticket != null && ticket.stamp != null) {
        storeWrite(_extendStored(conversationId, oldest, result.value, ticket));
      }
    }
    ref.read(olderLoadingProvider.notifier).set(false);
    _loadingOlder = false;
    final now = state.value;
    if (result is! Ok<List<Message>> || now == null) return;
    final shown = {for (final m in now) m.id};
    final fresh = [
      for (final m in result.value)
        if (!shown.contains(m.id) && !m.createdAt.isAfter(oldest.createdAt)) m,
    ];
    final page =
        result.value
            .where((m) => !m.createdAt.isAfter(oldest.createdAt))
            .length +
        leftOutOf(result.value)
            .where((at) => !at.isAfter(oldest.createdAt))
            .length;
    // Counted from the server's page, before shown rows are dropped: a row
    // live delivery already added must not make a full page look short.
    if (local != null) {
      _noOlder = local.end;
    } else if (page <= messagePageSize) {
      _noOlder = true;
    }
    final older = [
      for (final m in fresh)
        if (m.deletion != MessageDeletion.vanished && !_isHidden(m.id)) m,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (older.isEmpty) return;
    state = AsyncData([...older, ...now]);
    // The page came without previews, like the first read: one batched read
    // brings them, and with them each photo bubble's final size.
    unawaited(
      _fillPreviews(conversationId, () => ref.mounted && epoch == _epoch),
    );
  }

  /// Most older pages [loadUntil] reads for one quote tap (20 x 50 = 1000 messages).
  static const _maxQuotePages = 20;

  /// Pages older history in with [loadOlder] until the message [id] is shown.
  /// true = it is shown; false = the chat's start was reached without it (it
  /// no longer exists); null = unknown (a read failed or [_maxQuotePages]
  /// pages passed): the caller leaves the list alone.
  Future<bool?> loadUntil(String id) async {
    for (var i = 0; i < _maxQuotePages; i++) {
      final before = state.value;
      if (before == null) return null;
      if (before.any((m) => m.id == id)) return true;
      if (_noOlder) return false;
      await loadOlder();
      final after = state.value;
      if (!ref.mounted || after == null) return null;
      if (after.length == before.length && !_noOlder) return null;
    }
    return state.value?.any((m) => m.id == id) == true ? true : null;
  }

  /// The server page just read for [oldest] (rows at or before it, plus rows
  /// after) joins the stored block when that block reaches [oldest]: the phone
  /// then holds the page with no gap, so the chat's contiguous start moves
  /// down. A block that does not reach [oldest] is left alone.
  Future<void> _extendStored(
    String conversationId,
    Message oldest,
    List<Message> rows,
    _Ticket ticket,
  ) async {
    if (ticket.member != ref.read(currentUserIdProvider)) return;
    final store = ticket.store;
    final from = (await store.syncState(conversationId))?.contiguousFrom;
    if (from == null || from.isAfter(oldest.createdAt)) return;
    final older = [
      for (final m in rows)
        if (!m.createdAt.isAfter(oldest.createdAt)) m,
    ];
    await store.extendOlder(
      conversationId,
      [
        for (final m in older)
          if (m.deletion != MessageDeletion.vanished) m,
      ],
      askedAt: ticket.stamp,
      reachedStart:
          older.length +
              leftOutOf(rows)
                  .where((at) => !at.isAfter(oldest.createdAt))
                  .length <=
          messagePageSize,
    );
  }

  /// The mirror of [loadOlder] for a jumped window: reads the page after the
  /// newest shown message and appends it, so scrolling down always reaches the
  /// live end. A page shorter than [messagePageSize] is the live end: the
  /// window becomes the live list again (Realtime appends resume) and one
  /// verify read closes any gap. No-op unless [isJumped]; one read at a time;
  /// a failure is silent, the next scroll tries again.
  Future<void> loadNewer() async {
    final conversationId = ref.read(openConversationProvider);
    final current = state.value;
    if (!_jumped ||
        conversationId == null ||
        current == null ||
        state.isLoading ||
        _loadingNewer) {
      return;
    }
    final newest = current.where((m) => !m.isPending).lastOrNull;
    if (newest == null) return;
    final epoch = _epoch;
    _loadingNewer = true;
    final result = await ref
        .read(chatRepositoryProvider)
        .messagesAround(conversationId, newest);
    if (!ref.mounted || epoch != _epoch) return;
    _loadingNewer = false;
    final now = state.value;
    if (!_jumped || result is! Ok<List<Message>> || now == null) return;
    final shown = {for (final m in now) m.id};
    final fresh = [
      for (final m in result.value)
        if (!shown.contains(m.id) && !m.createdAt.isBefore(newest.createdAt)) m,
    ];
    // Counted before dropping vanished rows: a short page is the live end.
    final live =
        fresh.length +
            leftOutOf(result.value)
                .where((at) => at.isAfter(newest.createdAt))
                .length <
        messagePageSize;
    final newer = [
      for (final m in fresh)
        if (m.deletion != MessageDeletion.vanished && !_isHidden(m.id)) m,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (live) {
      _jumped = false;
      _liveBeforeJump = null;
    }
    if (newer.isNotEmpty || live) state = AsyncData([...now, ...newer]);
    if (live) {
      unawaited(
        _verify(
          conversationId,
          () => ref.mounted && epoch == _epoch,
          markSeen: false,
        ),
      );
    }
  }

  /// Most pages read to close a hole before the list starts over at the newest page.
  static const _maxGapPages = 10;

  /// The rows between what is shown and [page], a full newest page that does not reach back to it (more than a page was missed): read forward page by page, so the list never has a hole. Null: stop, the read is stale, or the chat is rebuilt (a failed read or too much to page), which shows the newest page alone and loads older rows on scroll.
  Future<List<Message>?> _missedBefore(
    String conversationId,
    List<Message> page,
    bool Function() stale,
  ) async {
    // Only the rows surely without a hole count: a live row standing below is not one of them.
    final current = _unbroken(state.value) ?? const <Message>[];
    // A full server answer can still be empty here: all its rows were another chat's.
    if (page.isEmpty ||
        sentCount(page) < messagePageSize ||
        current.any((m) => m.id == page.first.id)) {
      return const [];
    }
    var anchor = current
        .where(
          (m) => !m.isPending && m.createdAt.isBefore(page.first.createdAt),
        )
        .lastOrNull;
    final gap = <Message>[];
    for (var i = 0; anchor != null; i++) {
      final from = anchor.createdAt;
      if (!from.isBefore(page.first.createdAt)) break;
      final more = i < _maxGapPages
          ? await ref
                .read(chatRepositoryProvider)
                .messagesAround(conversationId, anchor)
          : null;
      if (stale()) return null;
      if (more is! Ok<List<Message>>) {
        ref.invalidateSelf();
        return null;
      }
      final newer = [
        for (final m in more.value)
          if (m.createdAt.isAfter(from)) m,
      ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      if (newer.isEmpty) break;
      gap.addAll(newer);
      anchor = newer.last;
    }
    return gap;
  }

  /// The first read can be served before the join took effect on the server:
  /// a message sent in between is in neither it nor the stream. A second read,
  /// after both, closes that window. Merged by id, so nothing is shown twice;
  /// an edit or delete that landed in the window replaces the old row.
  Future<void> _verify(
    String conversationId,
    bool Function() alive, {
    bool mayMiss = true,
    bool markSeen = true,
  }) async {
    if (!alive() || !ref.mounted) return;
    // From here the question "is anything missing?" is open; a failed answer leaves it open.
    if (mayMiss) _gapAfter ??= _newest(state.value);
    // A delete or hide made meanwhile does not end the read: hidden rows are skipped below and in _persist, and a deleted row is never rolled back (_newer).
    bool stale() =>
        !alive() ||
        !ref.mounted ||
        _jumped ||
        _reading ||
        ref.read(openConversationProvider) != conversationId;
    final landed = <String, Message>{};
    _landed.add(landed);
    final List<Message> answer;
    final _Ticket? ticket;
    try {
      final store = phoneStoreOf(ref);
      ticket = store == null ? null : await _stamp(store);
      if (stale()) return;
      final result = await ref
          .read(chatRepositoryProvider)
          .messages(conversationId);
      if (stale()) return;
      ref
          .read(behindProvider.notifier)
          .report(
            'chat',
            ok: switch (result) {
              Err(:final failure) => failure is DeniedFailure,
              _ => true,
            },
          );
      if (result is! Ok<List<Message>>) return;
      final page = result.value;
      final gap = await _missedBefore(conversationId, page, stale);
      if (gap == null) return;
      final inPage = {for (final m in page) m.id};
      answer = _sinceAsked(conversationId, landed.values, [
        for (final m in gap)
          if (!inPage.contains(m.id)) m,
        ...page,
      ]);
    } finally {
      _landed.remove(landed);
    }
    if (stale()) return; // the chat closed while the reads ran
    final current = state.value;
    if (current == null) return;
    _persist(answer, ticket: ticket);
    var next = _withHeld(current);
    _endGap();
    for (final m in answer) {
      if (m.deletion == MessageDeletion.vanished || _isHidden(m.id)) {
        continue;
      }
      final i = next.indexWhere((x) => x.id == m.id);
      if (i < 0) {
        next = [...next, m];
      } else if (_newer(m, next[i])) {
        final kept = next[i].attachmentPreview;
        next = [...next]
          ..[i] = m.attachmentPreview == null && kept != null
              ? m.withPreview(kept)
              : m;
      }
    }
    if (identical(next, current)) return;
    state = AsyncData(
      [...next]..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
    );
    // A caught-up message on screen is read like a live one.
    final had = {for (final m in current) m.id};
    if (markSeen &&
        next.any((m) => !had.contains(m.id) && !m.isFrom(_me ?? '')) &&
        chatSeen(ref, conversationId)) {
      _unmarked = false;
      unawaited(
        ref.read(conversationListProvider.notifier).markRead(conversationId),
      );
    }
  }

  /// [answer], a server read of the newest messages of [conversationId],
  /// brought up to what this phone stored since it was asked ([landed]): a new
  /// row is added, and a later delete or edit wins over the answer's row. So an
  /// older answer drops and rolls back nothing it could not know.
  static List<Message> _sinceAsked(
    String conversationId,
    Iterable<Message> landed,
    List<Message> answer,
  ) {
    if (landed.isEmpty) return answer;
    final rows = {for (final m in answer) m.id: m};
    for (final m in landed) {
      if (m.conversationId != conversationId) continue;
      final row = rows[m.id];
      if (row != null
          ? m.deletion == MessageDeletion.vanished || _newer(m, row)
          : answer.isEmpty || !m.createdAt.isBefore(answer.first.createdAt)) {
        rows[m.id] = m;
      }
    }
    return rows.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// Whether [read] is a later state of [shown] than what is on screen: a
  /// delete, or a later edit. Never the other way round -- a read that began
  /// before a live event must not undo it.
  static bool _newer(Message read, Message shown) {
    if (shown.isDeleted) return false;
    if (read.isDeleted) return true;
    final at = read.editedAt;
    final was = shown.editedAt;
    return at != null && (was == null || at.isAfter(was));
  }

  /// Reconciles this conversation's shown list with [SendQueueController]'s
  /// pending list for it: a new id is upserted in place (added if unseen,
  /// replacing an existing entry with the same id -- covers both a brand
  /// new pending bubble and the resolved row published just before the
  /// queue drops it, see SendQueueController._drain); an id that leaves the
  /// queue is removed from here only while still pending -- once resolved
  /// it was already upserted to the final, non-pending message above, and
  /// must stay.
  void _onQueueChanged(List<Message>? previous, List<Message> next) {
    // His own message just queued goes to the newest, as today.
    if (_reading &&
        next.any((m) => !(previous?.any((p) => p.id == m.id) ?? false))) {
      release();
    }
    // Sending from a jumped window goes back to live first, so the sent
    // message shows at the bottom without a gap.
    if (_jumped && next.isNotEmpty) returnToLive();
    _persist(next);
    final current = state.value;
    if (current == null) return;
    var list = current;
    for (final m in next) {
      final i = list.indexWhere((x) => x.id == m.id);
      if (i < 0) {
        list = [...list, m];
      } else if (!identical(list[i], m)) {
        list = [...list]..[i] = m;
      }
    }
    final nextIds = {for (final m in next) m.id};
    for (final m in previous ?? const <Message>[]) {
      if (nextIds.contains(m.id)) continue;
      final i = list.indexWhere((x) => x.id == m.id);
      if (i >= 0 && list[i].isPending) {
        list = [...list]..removeAt(i);
      }
    }
    if (!identical(list, current)) state = AsyncData(list);
  }

  String? get _me => switch (ref.read(sessionControllerProvider).value) {
    Allowed(:final member) => member.userId,
    _ => null,
  };

  /// A message deleted for everyone replaces its old self. Its files go by the
  /// store's erase note, which keeps a photo another message uses; a phone with
  /// no such store drops the cached photo here.
  void _deleted(Message message) {
    if (_held.containsKey(message.id)) _held[message.id] = message;
    final current = state.value;
    if (current == null) return;
    final i = current.indexWhere((m) => m.id == message.id);
    if (i < 0) return;
    final old = current[i];
    final path = old.attachmentPath;
    if (path != null && phoneStoreOf(ref) is! LeftoverStore) {
      unawaited(ref.read(attachmentCacheProvider).remove(path));
    }
    // A vanishing message keeps its text for the moment it takes to animate
    // away on this screen; the server no longer has it.
    final shown = message.deletion == MessageDeletion.vanished
        ? Message(
            id: old.id,
            conversationId: old.conversationId,
            senderId: old.senderId,
            body: old.body,
            createdAt: old.createdAt,
            deletion: MessageDeletion.vanished,
          )
        : message;
    state = AsyncData([...current]..[i] = shown);
  }

  /// An edited message replaces its old self, in place, on this screen --
  /// and on every other open screen through the same Realtime update.
  void _edited(Message message) {
    if (_held.containsKey(message.id)) _held[message.id] = message;
    final current = state.value;
    if (current == null) return;
    final i = current.indexWhere((m) => m.id == message.id);
    if (i < 0) return;
    state = AsyncData([...current]..[i] = _keepText(current[i], message));
  }

  /// [fresh] unless it is only the locked placeholder of a message whose readable text is already shown (the echo of my own locked send): then the shown text stays.
  Message _keepText(Message shown, Message fresh) =>
      isLockedPlaceholder(fresh.body) &&
          !isLockedPlaceholder(shown.body) &&
          fresh.deletion == null
      ? LockedContent.of(shown).on(fresh, sealed: shown.sealed)
      : fresh;

  /// Deletes [message] for everyone (the member's own, or any member's when
  /// they are a group admin). The placeholder shows here at once and is
  /// rolled back when the server refuses; other open screens get it through
  /// Realtime.
  Future<Result<void>> deleteForEveryone(Message message) async {
    // What the server will leave (a vanish inside 15 min): shown at the tap;
    // the Realtime echo corrects it if the clocks disagree at the edge.
    final placeholder = Message(
      id: message.id,
      conversationId: message.conversationId,
      senderId: message.senderId,
      body: '',
      createdAt: message.createdAt,
      deletion: deletionOnDelete(
        ownMessage: message.senderId == _me,
        createdAt: message.createdAt,
        now: DateTime.now(),
      ),
      deletedBy: _me,
      deletedByAdmin: message.senderId != _me,
    );
    _deleted(placeholder);
    final keep = _ownAnswer(message.conversationId);
    final result = await ref
        .read(chatRepositoryProvider)
        .deleteForEveryone(message);
    if (result is Err && ref.mounted) _replace(message);
    if (result is Ok) {
      keep(placeholder);
      if (message.albumCard && ref.mounted) unawaited(_closeAlbum(message));
    }
    return result;
  }

  /// When the last card of an album in this chat is gone, the other member may not read the album any more. Best effort: a refusal changes nothing here.
  Future<void> _closeAlbum(Message card) async {
    final album = card.albumId;
    if (album == null || card.senderId != _me) return;
    final store = phoneStoreOf(ref);
    final repository = ref.read(stickerRepositoryProvider);
    // shortcut: reads the whole stored chat; deleting an album card is rare.
    final stored = store == null
        ? state.value ?? const <Message>[]
        : await store.newest(card.conversationId, limit: 1 << 20);
    if (stored.any(
      (m) => m.id != card.id && m.albumId == album && !m.isDeleted,
    )) {
      return;
    }
    await repository.closeAlbumTo(card.conversationId, album);
  }

  /// Hides [message] from this member only (delete for me). It leaves the
  /// list at once and comes back when the server refuses.
  Future<Result<void>> hideForMe(Message message) async {
    _hidden[message.id] = _me;
    // A read in flight must not put it back from what was stored since it was asked.
    for (final landed in _landed) {
      landed.remove(message.id);
    }
    final current = state.value;
    if (current != null) {
      state = AsyncData([
        for (final m in current)
          if (m.id != message.id) m,
      ]);
    }
    final result = await ref.read(chatRepositoryProvider).hideForMe(message);
    if (result is Ok && ref.mounted) {
      final store = phoneStoreOf(ref);
      // The opener must not bring the hidden row back from its waiting list.
      ref.read(messageOpenerProvider).forget(message.id);
      if (store != null) storeWrite(store.remove(message.id));
    }
    if (result is Err) _hidden.remove(message.id);
    if (result is Err && ref.mounted) {
      final now = state.value;
      if (now != null && !now.any((m) => m.id == message.id)) {
        state = AsyncData(
          [...now, message]..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
        );
      }
    }
    return result;
  }

  /// Puts [message] back in its place (a refused delete), keeping every
  /// other change made meanwhile.
  void _replace(Message message) {
    final current = state.value;
    if (current == null) return;
    final i = current.indexWhere((m) => m.id == message.id);
    if (i < 0) return;
    state = AsyncData([...current]..[i] = message);
  }

  static int _lastEdit = 0;

  /// Edits the member's own [message] to [body]. The screen shows an [Err]'s
  /// reason; on success the new text shows here at once, and on every other
  /// open screen through Realtime.
  Future<Result<Message>> editMessage(Message message, String body) async {
    final text = body.trim();
    // The lock decision and the answer are held against the chat that is open, never the label of the stored row (CWE-345).
    final chat = ref.read(openConversationProvider);
    if (chat == null) return const Err(DeniedFailure());
    final keep = _ownAnswer(chat);
    // A photo keeps its file and album, a text drops its link card.
    final content = LockedContent.of(message).withText(text);
    // Later than the one before, also when the phone's clock was set back meanwhile.
    final edit = _lastEdit = max(
      _lastEdit + 1,
      DateTime.now().millisecondsSinceEpoch,
    );
    // A private chat and a locked group edit the locked text with a fresh ciphertext; any other chat edits it plain. A locking failure edits nothing (never plain).
    Future<Result<QueuedCiphertext?>> seal([GroupKeysStaleFailure? after]) =>
        ref
            .read(textLockerProvider)
            .lockContent(
              conversationId: chat,
              messageId: message.id,
              content: content,
              edit: edit,
              after: after,
            );
    final lock = await seal();
    final Result<Message> result;
    switch (lock) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        result = await ref
            .read(chatRepositoryProvider)
            .editMessage(message, body);
      case Ok(:final value?):
        final repository = ref.read(encryptedMessageRepositoryProvider);
        if (repository == null) return const Err(DeniedFailure());
        final edited = await sendWithFreshKeys(
          value,
          send: (locked) => repository.edit(
            id: message.id,
            ciphertext: locked.ciphertext,
            olmType: locked.olmType,
          ),
          again: seal,
        );
        // The stored row only holds the placeholder: this phone keeps the new text (an edit drops the link card).
        result = switch (edited) {
          Ok(:final value) => Ok(
            content.on(
              Message(
                id: message.id,
                conversationId: value.conversationId,
                senderId: message.senderId,
                body: '',
                createdAt: message.createdAt,
                editedAt: value.editedAt ?? DateTime.now(),
                replyTo: message.replyTo,
                forwarded: message.forwarded,
                sentHash: value.sentHash,
              ),
            ),
          ),
          Err(:final failure) => Err(failure),
        };
    }
    if (result case Ok(:final value)) {
      // An answer that names another chat is a failed edit: the old text stays.
      if (value.conversationId != chat) {
        return Err(NetworkFailure.localized((s) => s.failServer));
      }
      if (keep(value)) _edited(value);
    }
    return result;
  }

  void _append(Message message) {
    final current = state.value;
    if (current == null) return;
    final i = current.indexWhere((m) => m.id == message.id);
    if (i < 0) {
      // My own photo's stored row (the Realtime echo or the POST answer,
      // whichever is first) takes the pending bubble's place and keeps its
      // local image: one bubble, never two, and no swap to the downloaded
      // copy. Matched by caption and the photo's own preview (see
      // Message.isPendingOf), so photos in the air together never swap.
      final p = message.attachmentPath != null && message.isFrom(_me ?? '')
          ? current.indexWhere((m) => m.isPendingOf(message))
          : -1;
      // Only a truly new row is gated: a shown one (or my own pending photo) is replaced where it stands, also while the list stands still. A jumped window has no live end: appending there would leave a gap.
      if (p < 0) {
        if (_jumped) return;
        if (_reading) {
          if (!message.isFrom(_me ?? '')) return; // saved already
          release();
        }
      }
      if (p < 0 && !message.isPending) {
        // While missed pages are out, another person's live row would stand right after the old rows; it is saved already and lands with the pages.
        final after = _gapAfter;
        if (after != null &&
            !message.isFrom(_me ?? '') &&
            message.createdAt.isAfter(after)) {
          _hold(message);
          return;
        }
        // A row older than the oldest shown one (Realtime delivered it late) is
        // ignored, like the open's buffered merge: loadOlder fetches it in
        // order. A row inside the shown range goes in sorted, never at the end.
        final oldest = current.where((m) => !m.isPending).firstOrNull;
        if (oldest != null && message.createdAt.isBefore(oldest.createdAt)) {
          return;
        }
        final at = current.indexWhere(
          (m) => !m.isPending && m.createdAt.isAfter(message.createdAt),
        );
        state = AsyncData(
          at < 0 ? [...current, message] : ([...current]..insert(at, message)),
        );
        return;
      }
      state = AsyncData(
        p >= 0
            ? ([...current]
                ..[p] = message.withLocalImage(current[p].localImage))
            : [...current, message],
      );
    } else if (!identical(current[i], message)) {
      // The echo and the answer are both this message: keep the phone's
      // own photo across the second one.
      final kept = current[i].localImage;
      final text = _keepText(current[i], message);
      state = AsyncData(
        [...current]
          ..[i] = text.localImage == null && kept != null
              ? text.withLocalImage(kept)
              : text,
      );
    }
  }

  /// The bubble shown from the phone while [image] uploads.
  Message _pendingPhoto(
    String conversationId,
    PickedImage image,
    String body,
    String id,
  ) => Message(
    id: id,
    conversationId: conversationId,
    senderId: _me ?? '',
    body: body.trim(),
    createdAt: DateTime.now(),
    localImage: image.bytes,
    attachmentPreview: image.preview,
    photoGroup: image.photoGroup,
  );

  /// Takes the messages with these ids out of the shown list (pending
  /// bubbles of photos that will not be sent).
  void _dropMessages(Set<String> ids) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData([
      for (final m in current)
        if (!ids.contains(m.id)) m,
    ]);
  }

  /// Sends [chosen], picked in the attachment sheet's own grid, with an
  /// optional [body].
  ///
  /// [shown] is the pending bubble of this photo when the caller (see
  /// [sendImages]) has already put it in the list; then none is added here.
  ///
  /// Returns null when [chosen] is null -- the member backed out of the
  /// sheet, which is not a failure, and the composer must not report one.
  Future<Result<Message>?> sendImage({
    String body = '',
    PickedImage? chosen,
    Message? shown,
  }) async {
    final conversationId = ref.read(openConversationProvider);
    if (conversationId == null) return const Err(DeniedFailure());
    final image = chosen;
    if (image == null) return null;

    // Shown at once from the phone while it uploads; replaced by the stored
    // message, or taken away again if the upload fails.
    final pending =
        shown ??
        _pendingPhoto(
          conversationId,
          image,
          body,
          'pending-${DateTime.now().microsecondsSinceEpoch}',
        );
    if (shown == null) {
      returnToLive(); // no-op unless jumped; see _onQueueChanged
      _append(pending);
    }
    final replyTo = ref.read(replyingToProvider)?.id;
    final keep = _ownAnswer(conversationId);
    final result =
        await ref
            .read(lockedSenderProvider)
            .sendPhoto(conversationId, image, body: body, replyTo: replyTo) ??
        await ref
            .read(chatRepositoryProvider)
            .sendImage(
              conversationId: conversationId,
              image: image,
              body: body,
              replyTo: replyTo,
            );
    if (!ref.mounted) return result;
    // Stored row first: it takes the pending bubble's place (see _append),
    // so the photo never leaves the screen. Whatever pending is left over
    // (a failed send) is removed after.
    if (result case Ok(:final value)) {
      if (keep(value)) {
        _append(value);
        // The phone's own copy stays on the stored entry to the end, even when
        // the stored row was not paired with its pending bubble above.
        final stored = state.value;
        final at = stored?.indexWhere((m) => m.id == value.id) ?? -1;
        if (stored != null && at >= 0 && stored[at].localImage == null) {
          state = AsyncData(
            [...stored]..[at] = stored[at].withLocalImage(pending.localImage),
          );
        }
      }
      if (ref.mounted) ref.read(replyingToProvider.notifier).clear();
    }
    final current = state.value;
    if (current != null && current.any((m) => m.id == pending.id)) {
      state = AsyncData([
        for (final m in current)
          if (m.id != pending.id) m,
      ]);
    }
    return result;
  }

  /// Sends the phone contact [contact] to the open conversation: shown at once
  /// as a pending bubble, then the server stores it under the same client-made
  /// id, so a retried send is harmless and the Realtime echo of the stored row
  /// replaces the bubble in place. Returns the server's answer; a failed send
  /// takes the bubble away.
  Future<Result<void>> sendContact(SharedContact contact) async {
    final conversationId = ref.read(openConversationProvider);
    if (conversationId == null || !contact.isSendable) {
      return const Err(DeniedFailure());
    }
    final id = randomMessageId();
    final pending = Message(
      id: id,
      conversationId: conversationId,
      senderId: _me ?? '',
      body: contact.body,
      createdAt: DateTime.now(),
      contact: true,
      sending: true,
    );
    returnToLive(); // no-op unless jumped; see _onQueueChanged
    _append(pending);
    final keep = _ownAnswer(conversationId);
    final locked = await ref.read(lockedSenderProvider).send(pending);
    final Result<void> result =
        locked ??
        await ref
            .read(contactShareRepositoryProvider)
            .send(conversationId, id, contact);
    if (locked case Ok(:final value)) keep(value);
    if (!ref.mounted) return result;
    if (result is Ok) {
      _replace(
        Message(
          id: id,
          conversationId: conversationId,
          senderId: pending.senderId,
          body: contact.body,
          createdAt: pending.createdAt,
          contact: true,
        ),
      );
    } else {
      final current = state.value;
      if (current != null) {
        state = AsyncData([
          for (final m in current)
            if (m.id != id) m,
        ]);
      }
    }
    return result;
  }

  /// Sends the poll [draft] to the open conversation: shown at once as a
  /// pending bubble (the poll on it, votes closed until it is stored), then the
  /// server stores it under the same client-made id, so a retried send is
  /// harmless and the Realtime echo of the stored row replaces the bubble in
  /// place. Returns the server's answer; a failed send takes the bubble away.
  /// In a private chat it goes locked and keeps its options on the message.
  Future<Result<void>> sendPoll(PollDraft draft) async {
    final conversationId = ref.read(openConversationProvider);
    if (conversationId == null) return const Err(DeniedFailure());
    final id = randomMessageId();
    final question = draft.question.trim();
    final options = cleanPollOptions(draft.options);
    final pending = Message(
      id: id,
      conversationId: conversationId,
      senderId: _me ?? '',
      body: question,
      createdAt: DateTime.now(),
      poll: true,
      sending: true,
    );
    returnToLive(); // no-op unless jumped; see _onQueueChanged
    ref
        .read(pollsProvider.notifier)
        .addLocal(
          Poll(
            messageId: id,
            question: question,
            options: [
              for (var i = 0; i < options.length; i++)
                PollOption(id: 'local-$id-$i', text: options[i], votes: 0),
            ],
            multiple: draft.multiple,
            anonymous: draft.anonymous,
            closed: false,
            voters: 0,
          ),
        );
    _append(pending);
    final clean = PollDraft(
      question: question,
      options: options,
      multiple: draft.multiple,
      anonymous: draft.anonymous,
    );
    final keep = _ownAnswer(conversationId);
    var locked = await _sendLockedPoll(pending, clean);
    Result<void> result =
        locked ??
        await ref
            .read(pollRepositoryProvider)
            .createPoll(conversationId, id, draft);
    if (locked == null &&
        result is Err<void> &&
        result.failure is GroupKeysStaleFailure &&
        ref.mounted) {
      // A group that was locked while the phone still thought it was not.
      ref.read(groupLockerProvider).stale(conversationId);
      locked = await _sendLockedPoll(pending, clean);
      if (locked != null) result = locked;
    }
    if (locked case Ok(:final value)) keep(value);
    if (!ref.mounted) return result;
    if (locked case Ok(:final value)) {
      _replace(value);
    } else if (result is Ok) {
      // Stored: no longer pending. The real option ids come with a reload.
      _replace(
        Message(
          id: id,
          conversationId: conversationId,
          senderId: pending.senderId,
          body: question,
          createdAt: pending.createdAt,
          poll: true,
        ),
      );
      unawaited(ref.read(pollsProvider.notifier).ensure(id, force: true));
    } else {
      final current = state.value;
      if (current != null) {
        state = AsyncData([
          for (final m in current)
            if (m.id != id) m,
        ]);
      }
    }
    return result;
  }

  /// The locked poll [draft] as the message [pending]; null when the chat is not a private one. Only this phone can read it again, so a lost answer is asked for once more with the same bytes.
  Future<Result<Message>?> _sendLockedPoll(
    Message pending,
    PollDraft draft,
  ) async {
    final sender = ref.read(lockedSenderProvider);
    final message = LockedContent(
      text: draft.question,
      poll: draft,
    ).on(pending);
    QueuedCiphertext? kept;
    var sent = await sender.send(
      message,
      onLocked: (v) {
        kept = v;
        // The echo of the stored row says nothing: it takes the options over from the bubble (see _keepText).
        if (ref.mounted) _replace(message);
      },
    );
    if (sent case Err(failure: NetworkFailure(offline: true))
        when kept != null) {
      sent = await sender.send(message, kept: kept);
    }
    if (sent is Err<Message> && ref.mounted) {
      // The echo came although the answer did not: it is stored.
      final echo = state.value
          ?.where((m) => m.id == message.id && !m.isPending)
          .firstOrNull;
      if (echo != null) return Ok(echo);
    }
    return sent;
  }

  /// Sends [images] to the open conversation, one message per photo, in
  /// order -- [body] as the caption of the first only, the rest with none.
  /// Photos picked together become albums of at most 10 sharing a group id
  /// (a lone leftover photo stays a plain photo); an album's pending
  /// bubbles all show at once, before the first upload, and each turns
  /// into its stored photo in turn.
  /// Stops at the first [Err] and returns it, taking the bubbles of the
  /// photos not sent off the screen; otherwise returns [Ok(null)] once
  /// every image has been sent. An empty [images] sends nothing and
  /// returns [Ok(null)] at once.
  Future<Result<void>> sendImages(
    List<PickedImage> images, {
    String body = '',
  }) async {
    if (images.isEmpty) return const Ok(null);
    final conversationId = ref.read(openConversationProvider);
    if (conversationId == null) return const Err(DeniedFailure());
    for (var start = 0; start < images.length; start += 10) {
      final end = start + 10 < images.length ? start + 10 : images.length;
      final group = end - start > 1 ? randomMessageId() : null;
      final chunk = [
        for (var i = start; i < end; i++)
          group == null ? images[i] : images[i].inGroup(group),
      ];
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final shown = [
        for (var k = 0; k < chunk.length; k++)
          _pendingPhoto(
            conversationId,
            chunk[k],
            start + k == 0 ? body : '',
            'pending-$stamp-$k',
          ),
      ];
      returnToLive(); // no-op unless jumped; see _onQueueChanged
      shown.forEach(_append);
      for (var k = 0; k < chunk.length; k++) {
        final result = await sendImage(
          body: start + k == 0 ? body : '',
          chosen: chunk[k],
          shown: shown[k],
        );
        if (result case Err(:final failure)) {
          if (ref.mounted) {
            _dropMessages({for (final m in shown.skip(k + 1)) m.id});
          }
          return Err(failure);
        }
      }
    }
    return const Ok(null);
  }

  /// A short-lived URL for an attachment, or an [Err] with its reason.
  Future<Result<Uri>> attachmentUrl(String path) =>
      ref.read(chatRepositoryProvider).attachmentUrl(path);

  /// Sends a copy of [message] to each of [conversationIds]; the chat list
  /// then shows them. With [album], every photo of the album [message]
  /// belongs to is sent, in order, as a new album of its own in each
  /// target chat (a fresh group id per target, never the original); a
  /// single photo is forwarded without any group.
  Future<Result<void>> forward(
    Message message,
    List<String> conversationIds, {
    bool album = false,
  }) async {
    final photos = album
        ? albumOf(state.value ?? const <Message>[], message)
        : [message];
    Result<void> result = const Ok(null);
    if (photos.length < 2) {
      // One message (a lone photo leaves any album).
      final one = photos.first;
      result = await _forwardOne(
        one.photoGroup == null ? one : one.withPhotoGroup(null),
        conversationIds,
      );
    } else {
      // An album: every target gets its own fresh group id.
      for (final target in conversationIds) {
        final group = randomMessageId();
        for (final photo in photos) {
          result = await _forwardOne(photo.withPhotoGroup(group), [target]);
          if (result is Err) break;
        }
        if (result is Err) break;
      }
    }
    if (result is Ok && ref.mounted) {
      unawaited(ref.read(conversationListProvider.notifier).reloadQuietly());
    }
    return result;
  }

  /// Forwards one message to each target. A private chat gets it locked again under a key of its own (a photo or file is read on this phone and locked anew), any other chat the ordinary copy. A failure stops the forward; nothing meant for a private chat is ever sent readable.
  Future<Result<void>> _forwardOne(
    Message message,
    List<String> conversationIds,
  ) async {
    // A message this phone could not unlock only has the placeholder as text: never forward that.
    if (isLockedPlaceholder(message.body)) {
      return const Err(DeniedFailure());
    }
    final sender = ref.read(lockedSenderProvider);
    for (final target in conversationIds) {
      final copy = Message(
        id: randomMessageId(),
        conversationId: target,
        senderId: _me ?? '',
        body: message.body,
        createdAt: DateTime.now(),
        forwarded: true,
        attachmentPreview: message.attachmentPreview,
        photoGroup: message.photoGroup,
        file: message.file,
        stickerId: message.stickerId,
      );
      final keep = _ownAnswer(target);
      final locked = await sender.send(copy, fileOf: message);
      if (locked case Err(:final failure)) return Err(failure);
      if (locked case Ok(:final value)) {
        // Only this phone can read it again: kept like any message sent here.
        keep(value);
        continue;
      }
      // An ordinary chat. The server can copy a file only when it can read it: a locked one is sent anew from this phone.
      final sent =
          await sender.sendOpened(message, copy) ??
          await ref.read(chatRepositoryProvider).forward(message, [target]);
      if (sent case Err(:final failure)) return Err(failure);
    }
    return const Ok(null);
  }

  /// Forwards [message] to [conversationIds] and to [personIds]: a person
  /// with no chat yet gets a direct chat first (created on send). The first
  /// chat that cannot be created is the [Err]; nothing is sent then.
  Future<Result<void>> forwardTo(
    Message message, {
    required List<String> conversationIds,
    List<String> personIds = const [],
    bool album = false,
  }) async {
    final ids = [...conversationIds];
    for (final person in personIds) {
      final started = await ref
          .read(conversationListProvider.notifier)
          .startWith(person);
      switch (started) {
        case Ok(:final value):
          if (!ids.contains(value)) ids.add(value);
        case Err(:final failure):
          return Err(failure);
      }
    }
    return forward(message, ids, album: album);
  }

  /// Replaces the shown messages with a window around [anchor] (oldest
  /// first, anchor included) -- for jumping to a search hit older than what
  /// is currently loaded. The [Err] reason is the caller's to show; state is
  /// left as it was on failure. Call [returnToLive] to go back to the live,
  /// newest window.
  Future<Result<void>> jumpToAround(Message anchor) async {
    final conversationId = ref.read(openConversationProvider);
    if (conversationId == null) return const Err(DeniedFailure());
    _requestedAnchorId = anchor.id;
    final opened = _opened;
    final deletes = _deletes[conversationId] ?? 0;
    // From the phone when it provably holds the whole window, else the server.
    final store = phoneStoreOf(ref);
    final stamp = store == null ? null : _stamp(store);
    final local = await _storedAround(conversationId, anchor);
    if (local != null) {
      unawaited(_judgeStored(conversationId, local));
    }
    final ticket = local != null || stamp == null ? null : await stamp;
    if (!ref.mounted) return const Ok(null);
    final Result<List<Message>> result = local != null
        ? Ok(local)
        : await ref
              .read(chatRepositoryProvider)
              .messagesAround(conversationId, anchor);
    // The chat was deleted or opened anew meanwhile: nothing of this answer is kept or shown.
    if (opened != _opened || deletes != (_deletes[conversationId] ?? 0)) {
      return const Ok(null);
    }
    if (local == null && result is Ok<List<Message>> && ref.mounted) {
      _persist(result.value, ticket: ticket);
    }
    if (result case Ok(:final value)
        when ref.mounted &&
            ref.read(openConversationProvider) == conversationId &&
            _requestedAnchorId == anchor.id) {
      if (!_jumped) _liveBeforeJump = _unbroken(state.value);
      _endGap();
      _jumped = true;
      // A page read for the old list must not land in this window.
      _epoch++;
      _loadingOlder = false;
      _loadingNewer = false;
      ref.read(olderLoadingProvider.notifier).set(false);
      _noOlder = false;
      state = AsyncData([
        for (final m in value)
          if (!_isHidden(m.id)) m,
      ]);
    }
    return switch (result) {
      Ok() => const Ok(null),
      Err(:final failure) => Err(failure),
    };
  }

  /// Back to the live, newest window -- undoes [jumpToAround]. The live list
  /// shown before the jump is back at once (no network wait) and the re-read
  /// heals it. A no-op when nothing was jumped.
  void returnToLive() {
    if (!_jumped) return;
    _jumped = false;
    final live = _liveBeforeJump;
    _liveBeforeJump = null;
    if (live != null) {
      state = AsyncData([
        for (final m in live)
          if (!_isHidden(m.id)) m,
      ]);
    } else {
      _fromJump = true;
    }
    ref.invalidateSelf();
  }
}

part of 'chat_controllers.dart';

final conversationListProvider =
    AsyncNotifierProvider<ConversationListController, List<Conversation>>(
      ConversationListController.new,
      retry: _never,
    );

/// The conversation list. Failures surface as [AsyncError] carrying the
/// [Failure], so the screen always has a reason to show.
class ConversationListController extends AsyncNotifier<List<Conversation>> {
  /// Batches a save after a live update so a burst of incoming messages
  /// costs one disk write, not one per message.
  Timer? _snapshotDebounce;

  /// Bumped by every build and every [catchUp], so a Realtime join that lands
  /// after a newer one started is dropped (ref.mounted cannot tell).
  int _gen = 0;

  /// The current all-conversations Realtime subscription.
  StreamSubscription<Message>? _live;

  /// Kept current by a Realtime subscription to every conversation the member
  /// belongs to. Subscribing happens BEFORE the first read and anything that
  /// arrives in between is buffered, the same way the message screen does it,
  /// so a message sent during the load is not lost.
  ///
  /// A subscription that cannot be established does not fail the list: the
  /// list still loads, and returning from a conversation refreshes it.
  @override
  Future<List<Conversation>> build() async {
    // Rebuilt from scratch for each account: never the last one's list.
    ref.watch(currentUserIdProvider);
    final ownerId = ref.read(currentUserIdProvider);
    final gen = ++_gen;
    // An erase the app was killed in the middle of is finished now.
    final opened = ownerId == null ? null : phoneStoreOf(ref);
    if (opened != null) unawaited(_eraseLeftovers(ref, opened));
    // And at once after any removal that leaves a note.
    if (opened is LeftoverStore) {
      (opened as LeftoverStore).onLeftover = () =>
          unawaited(_eraseLeftovers(ref, opened!));
    }
    _hidden
        .clear(); // a new build is a new owner: nothing of theirs stays hidden
    _pushCounted.clear();
    _changes.clear();
    ref.onDispose(() => unawaited(_live?.cancel()));
    // Riverpod 3 ALWAYS carries a previous value into a new AsyncLoading (or
    // a later AsyncError) via copyWithPrevious -- including one assigned
    // explicitly, right here, by this very build(): `state =
    // const AsyncLoading()` would still answer .value with the last owner's
    // rows, because copyWithPrevious merges with whatever state already held
    // (set by the framework itself before build() even starts, from the
    // previous owner's last settled list). AsyncData is the one exception --
    // AsyncData.copyWithPrevious always returns itself, ignoring what came
    // before -- so assigning a clean, empty AsyncData first launders the
    // slate, and the AsyncLoading assigned right after it only ever merges
    // with THAT (empty) value, never the old owner's. Both assignments land
    // before build()'s first await, so neither is ever observed on its own;
    // only the second is what the very first listener (an existing
    // subscriber, or a new one with fireImmediately) can ever see -- an
    // ordinary loading state whose .value is empty, not the previous owner's.
    // This is the one place every owner change routes through (the provider
    // lives for the app's whole run and only rebuilds when
    // currentUserIdProvider itself changes -- see its doc), so doing it here
    // makes it structurally impossible for a stale value to reach `_apply`,
    // `markRead`, `_saveCurrentIfData`, or an outside reader of `.value`
    // (conversation_list.dart, profile_pages.dart, ...): they all see an
    // AsyncLoading whose .value is the empty list (hasValue is true), not
    // the previous owner's rows, until THIS build's own settled data (the
    // disk cache below, or the server) lands.
    state = const AsyncData(<Conversation>[]);
    state = const AsyncLoading();
    // True for as long as THIS build is the current one. ref.mounted alone
    // cannot tell that apart from the Notifier being disposed outright: a
    // rebuild (e.g. an account change) reuses the same Notifier, so
    // ref.mounted stays true for a build already replaced by a newer one.
    // Registered synchronously, before the cache read below, so it is set
    // the moment this build is replaced OR the Notifier is disposed -- and
    // also guards the cache-restore state assignment right below.
    var alive = true;
    ref.onDispose(() => alive = false);
    StartupMarks.mark('list-build');
    // The store provider is unoverridden in most tests (it throws
    // UnimplementedError the moment it's read, not just on a failed disk
    // op), so this must be guarded the same as any other best-effort read.
    List<Conversation>? cached;
    List<Message>? pushRows;
    // Set while the store has not said what it holds (busy at the start).
    BusyAwareSnapshotStore? busyStore;
    if (ownerId != null) {
      try {
        final snapshot = ref.read(chatListSnapshotStoreProvider);
        if (snapshot is BusyAwareSnapshotStore) {
          final store = snapshot as BusyAwareSnapshotStore;
          final answer = await store.loadUnlessBusy(ownerId);
          if (answer == null) busyStore = store;
          cached = answer?.saved?.list;
          pushRows = answer?.saved?.push;
        } else if (snapshot is ChatListWithPushStore) {
          // One store call returns the list and the notification-saved rows.
          final both = await (snapshot as ChatListWithPushStore).loadWithPush(
            ownerId,
          );
          cached = both?.list;
          pushRows = both?.push;
        } else {
          cached = await snapshot.load(ownerId);
        }
      } catch (_) {
        cached = null;
      }
    }
    if (cached != null) {
      // Text the notification saved while the app was closed shows in the first frame too.
      cached = await _withPushRows(cached, pushRows);
      cached = await _withPendingLines(cached, ownerId!, {
        for (final m in pushRows ?? const <Message>[]) m.id,
      });
    }
    if (cached != null && alive && ref.mounted) {
      state = AsyncData(cached);
      StartupMarks.mark('list-cached');
    }
    final buffered = <Message>[];
    var loaded = false;
    ref.onDispose(() => _snapshotDebounce?.cancel());
    // The Realtime join can take up to 15s and must never gate the list: it
    // starts alongside the fetch below instead of being awaited first.
    // Nothing can arrive before the join itself completes, and the
    // StreamController buffers anything that lands before `.listen` runs
    // here (see _inserts), so whichever of the join or the load finishes
    // first, nothing sent during the race is lost.
    _live = null;
    _joining = true;
    unawaited(
      ref
          .read(chatRepositoryProvider)
          .incomingAll()
          .then((opened) {
            _joining = false;
            if (alive && gen == _gen) _reportJoin(opened);
            if (opened case Ok(:final value)) {
              if (!alive || gen != _gen) {
                // This build was replaced or disposed while the join was
                // still out: listen only long enough to cancel, which tears
                // the channel down through the same onCancel -> leaveChannel
                // path a normal cancel uses, rather than leaving a live
                // subscription nothing owns.
                unawaited(value.listen((_) {}).cancel());
                return;
              }
              final sub = value.listen(
                (message) {
                  if (!_isCurrent(ownerId)) return;
                  if (!loaded) {
                    _persist(message);
                    buffered.add(message);
                  } else {
                    _apply(message);
                  }
                },
                // A dropped subscription only stops live updates; the
                // re-read on returning from a conversation still keeps the
                // list current.
                onError: (Object _) {},
              );
              _live = sub;
              ref.onDispose(sub.cancel);
            }
          })
          .catchError((Object e, StackTrace st) {
            _joining = false;
            if (alive && gen == _gen) {
              ref.read(behindProvider.notifier).report('live', ok: false);
            }
            // A join that throws before it can even answer Err (e.g.
            // _client.channel() itself) only costs the live part, same as
            // an Err from incomingAll() and a dropped subscription later --
            // the list still loads and refresh() still works.
            log('$e', name: 'sis.chat', error: e, stackTrace: st);
          }),
    );
    List<Conversation> list;
    try {
      list = await _load();
      loaded = true;
      var unknown = false;
      for (final message in buffered) {
        if (message.isDeleted || message.editedAt != null) {
          unknown = true; // a deletion or edit during the load: read again
          continue;
        }
        final next = _withMessage(list, message);
        if (next == null) {
          unknown = true;
        } else {
          list = next;
        }
      }
      // A buffered message for a conversation the first read did not contain
      // means one was started during the load: read again rather than drop it.
      if (unknown) list = await _load();
      _reportUnreadDelivered(list);
    } catch (e) {
      // A stored list already shown stays on every load error but a refusal
      // (DeniedFailure; the session controller handles a revoked member):
      // the member's own data beats an error box, and a small notice says it
      // is old.
      // A busy store has not said what it holds: ask again, with growing pauses, before this is an error.
      var pause = const Duration(milliseconds: 250);
      while (busyStore != null && e is! DeniedFailure) {
        await Future<void>.delayed(pause);
        if (!alive) return const [];
        // Another read answered meanwhile: it is newer than the saved list.
        if (state case AsyncData(:final value, isLoading: false)) {
          loaded = true; // live messages apply from here on
          return value;
        }
        final answer = await busyStore.loadUnlessBusy(ownerId!);
        if (!alive) return const [];
        if (answer != null) {
          busyStore = null;
          if (answer.saved case final saved?) {
            cached = await _withPushRows(saved.list, saved.push);
            cached = await _withPendingLines(cached, ownerId, {
              for (final m in saved.push) m.id,
            });
            if (!alive) return const [];
          }
        }
        pause *= 2;
        if (pause > const Duration(seconds: 2)) {
          pause = const Duration(seconds: 2);
        }
      }
      // Again: a read may have answered during the last waits.
      if (e is! DeniedFailure) {
        if (state case AsyncData(:final value, isLoading: false)) {
          loaded = true;
          return value;
        }
      }
      if (cached == null || e is DeniedFailure) rethrow;
      loaded = true;
      list = cached;
      return list;
    }
    if (ownerId != null && alive) _saveSnapshot(ownerId, list);
    StartupMarks.mark('list-fresh');
    return list;
  }

  /// Ids of notification-saved messages already counted as unread: the real row, which arrives later with the server's time, must not count the same message again.
  final _pushCounted = <String>{};

  /// [list] with the text the notification saved while the app was closed (push_inbox) as previews and unread counts. Best effort: any failure leaves [list] as it is.
  /// [preloaded] are the rows the snapshot read already returned; without them the push inbox is read here.
  Future<List<Conversation>> _withPushRows(
    List<Conversation> list, [
    List<Message>? preloaded,
  ]) async {
    final store = preloaded == null ? _pushInboxOf(ref) : null;
    if (preloaded == null && store == null) return list;
    try {
      var next = list;
      for (final m in preloaded ?? await store!.pushInbox()) {
        final applied = _withMessage(next, m);
        if (applied != null) {
          next = applied;
          _pushCounted.add(m.id);
        }
      }
      if (!identical(next, list)) StartupMarks.mark('list-push-rows');
      return next;
    } catch (_) {
      return list;
    }
  }

  /// [list] with the lines a plain push saved while the app was closed
  /// (see [PendingPushMessages]) as previews and unread counts, oldest
  /// first. A line whose real row is already in the message store counts
  /// nothing. Best effort: any failure leaves [list] as it is.
  Future<List<Conversation>> _withPendingLines(
    List<Conversation> list,
    String ownerId,
    Set<String> known,
  ) async {
    try {
      final lines = await _pendingLines(ref, ownerId, known);
      if (lines.isEmpty) return list;
      final store = phoneStoreOf(ref);
      final stored = <String>{};
      if (store != null) {
        for (final c in {for (final m in lines) m.conversationId}) {
          stored.addAll([
            for (final m in await store.newest(c, limit: 50)) m.id,
          ]);
        }
      }
      var next = list;
      for (final m in lines) {
        if (stored.contains(m.id)) continue;
        final applied = _withMessage(next, m);
        if (applied != null) {
          next = applied;
          _pushCounted.add(m.id);
        }
      }
      if (!identical(next, list)) StartupMarks.mark('list-push-rows');
      return next;
    } catch (_) {
      return list;
    }
  }

  /// Fire-and-forget: the store itself never throws once read (see
  /// ChatListSnapshotStore's contract), but reading the provider does, when
  /// nothing overrides it (most tests) -- guarded the same as [build]'s read.
  void _saveSnapshot(String ownerId, List<Conversation> conversations) {
    try {
      unawaited(
        ref.read(chatListSnapshotStoreProvider).save(ownerId, conversations),
      );
    } catch (_) {
      // No store configured: nothing to save to.
    }
  }

  /// Writes a live [message] to the on-phone store (best effort), so chats
  /// that are not open stay current; a legacy `vanished` row leaves it.
  void _persist(Message message) {
    final store = phoneStoreOf(ref);
    if (store == null) return;
    storeWrite(
      message.deletion == MessageDeletion.vanished
          ? _removeVanished(ref, store, message)
          : store.upsertAll([message]),
    );
  }

  /// The server accepted the member's delete of [id]: the phone's copy goes now, by the same erase as a chat the list dropped.
  void eraseDeleted(String id) {
    final store = phoneStoreOf(ref);
    if (store != null) _eraseChat(store, id);
  }

  /// The one erase of a chat, for every road: its rows, then what it kept outside the database.
  void _eraseChat(MessageStore store, String id) => storeWrite(
    store.deleteConversation(id).then((_) => _eraseLeftovers(ref, store)),
  );

  /// Chats the server dropped and has not listed since.
  final _gone = <String>{};

  /// The ids of the latest answered list.
  var _answeredIds = <String>{};

  /// Chats that were on the list (or taken off it for a delete) but are not in
  /// the server's [list] any more: their stored messages are erased from the
  /// phone. A group the member left is still in the server list, so it stays.
  /// [listed], [kept] (taken off for a delete) and [stored] are the chats known
  /// when [list] was asked: only those can be gone. Any other may be newer
  /// than the answer and is left alone.
  void _purgeGone(
    List<Conversation> list,
    Set<String>? hidden, {
    required Set<String> listed,
    required Set<String> kept,
    required Future<Set<String>>? stored,
  }) {
    final account = ref.read(currentUserIdProvider);
    final store = phoneStoreOf(ref);
    if (store == null || stored == null) return;
    final now = {for (final c in list) c.id};
    _answeredIds = now;
    // On the last list, not taken off by us, and no longer there.
    final dropped = listed
        .difference(_hidden)
        .difference(now)
        .difference(_gone);
    _gone
      ..addAll(dropped)
      ..removeAll(now);
    // Stored chats too: one deleted on the server while the app was closed was never in memory.
    // An empty list also comes from a session that lost access: erase only when the server still knows this same member. Asked only then.
    final auth = now.isEmpty ? ref.read(authRepositoryProvider) : null;
    unawaited(
      stored.then((ids) async {
        if (auth != null) {
          final mine = switch (await auth.currentMember()) {
            Ok(:final value) => value.userId == account,
            _ => false,
          };
          if (!mine || !_isCurrent(account)) return;
        }
        for (final id in {...listed, ...kept, ...ids}.difference(now)) {
          // A newer answer, landed since, holds it.
          if (_answeredIds.contains(id)) continue;
          _eraseChat(store, id);
          if (!_isCurrent(account)) continue;
          // Unsent text goes with a chat gone for good. One the member can still write in (deleted, here or on another device) loses it only at the answer that drops it: a text typed later stays.
          final writable = hidden?.contains(id) ?? false;
          if (writable
              ? dropped.contains(id)
              : hidden != null || _gone.contains(id)) {
            ref.read(draftsProvider.notifier).forget(id);
          }
        }
      }),
    );
  }

  /// This member's own just-sent message as the preview (its readable text; the server row of a locked message only holds the placeholder).
  void showSent(Message message) {
    if (message.senderId == ref.read(currentUserIdProvider)) _apply(message);
  }

  /// Rows the change feed just wrote to the phone: previews and unread counts move at once, without waiting for the server list. Deleted or edited rows and chats the list does not know are left to the next full read.
  void applyFromStore(List<Message> rows) {
    final current = state.value;
    if (current == null) return;
    final fresh = [
      for (final m in rows)
        if (!m.isDeleted && m.editedAt == null) m,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    _change((rows) {
      var next = rows;
      for (final m in fresh) {
        next = _withMessage(next, m) ?? next;
      }
      return next;
    });
  }

  /// Moves [message] into its conversation's preview. A message for a
  /// conversation the list has never seen means someone started one with
  /// this member, so the list is re-read rather than guessed at.
  void _apply(Message message) {
    _persist(message);
    final current = state.value;
    if (current == null) return;
    // A deletion can change which message a conversation previews, and the
    // list does not hold the one before it: read again.
    if (message.isDeleted) {
      reloadQuietly();
      return;
    }
    if (message.editedAt != null) {
      // Only when the edited message is still the previewed one -- an edit
      // to an older message further up the conversation changes nothing
      // shown in the list.
      _changeRow(
        ref.read(currentUserIdProvider),
        message.conversationId,
        (c) => (c.lastMessageAt?.isAtSameMomentAs(message.createdAt) ?? false)
            ? c.withPreview(message)
            : c,
      );
      return;
    }
    final me = switch (ref.read(sessionControllerProvider).value) {
      Allowed(:final member) => member.userId,
      _ => null,
    };
    if (message.senderId != me) {
      _reportDelivered(message.conversationId, message.createdAt);
    }
    final before = current
        .where((c) => c.id == message.conversationId)
        .firstOrNull
        ?.lastMessageAt;
    List<Conversation>? next;
    var unknown = false;
    _change((rows) {
      final applied = _withMessage(rows, message);
      unknown = applied == null;
      next = applied;
      return applied ?? rows;
    });
    if (unknown) {
      reloadQuietly();
    } else if (next case final shown?) {
      // A really newer message of someone else: the top card for a member who
      // is inside another chat. shown.first is that chat (moved up above).
      if (message.senderId != me &&
          (before == null || message.createdAt.isAfter(before))) {
        ref.read(messageNoticeProvider.notifier).consider(shown.first, message);
      }
    }
  }

  /// [list] with [message] as its conversation's preview, newest first; null
  /// when the conversation is not in [list]. An older message never replaces
  /// a newer preview, so a late or repeated delivery is harmless -- and is
  /// never counted as unread twice.
  List<Conversation>? _withMessage(List<Conversation> list, Message message) {
    final index = list.indexWhere((c) => c.id == message.conversationId);
    if (index < 0) return null;
    final existing = list[index];
    final me = switch (ref.read(sessionControllerProvider).value) {
      Allowed(:final member) => member.userId,
      _ => null,
    };
    // A sender the list does not know yet (someone added to this group since
    // the list was read) cannot be named or coloured: null makes the caller
    // read the list again, as for an unknown conversation.
    if (existing.isGroup &&
        !existing.isSystem &&
        message.senderId != me &&
        !existing.senders.containsKey(message.senderId)) {
      return null;
    }
    final at = existing.lastMessageAt;
    // Not newer than the current preview -- a late delivery, or the same
    // message delivered twice -- leaves the list exactly as it was. Using
    // "older" here instead would let a duplicate move its conversation above
    // one with a genuinely newer message.
    if (at != null && !message.createdAt.isAfter(at)) {
      // The same message again, now readable (it was opened, or this phone's own copy arrived): the preview text is replaced in place.
      if (message.createdAt.isAtSameMomentAs(at) &&
          existing.lastMessage != null &&
          isLockedPlaceholder(existing.lastMessage!) &&
          !isLockedPlaceholder(previewText(message))) {
        return [...list]
          ..[index] = existing.withLastMessage(previewText(message));
      }
      return list;
    }
    final updated = [...list]..removeAt(index);
    // Unread: someone else's message, in a conversation not on screen.
    final counted = _pushCounted.remove(message.id);
    final counts =
        !counted &&
        message.senderId != me &&
        !chatSeen(ref, message.conversationId);
    return [existing.withPreview(message, counts: counts), ...updated];
  }

  /// Marks [conversationId] read on the server, then clears its count here.
  /// A failure leaves the count as it was: better a stale badge than a
  /// conversation that looks read and is not.
  ///
  /// Applied during a re-read too, so the badge goes at once and an older
  /// answer cannot bring it back.
  Future<void> markRead(String conversationId) async {
    final ownerId = ref.read(currentUserIdProvider);
    final result = await ref
        .read(chatRepositoryProvider)
        .markRead(conversationId);
    // Checked before touching state: the list can be disposed, or the member changed, while the call is in flight.
    if (!ref.mounted || ref.read(currentUserIdProvider) != ownerId) return;
    // The open chat keeps one sign "not confirmed"; live_catch_up marks it again.
    final failed = switch (result) {
      Err(:final failure) => failure is! DeniedFailure,
      _ => false,
    };
    if (ref.read(openConversationProvider) == conversationId &&
        (!failed || chatSeen(ref, conversationId))) {
      ref.read(behindProvider.notifier).report('read', ok: !failed);
    }
    if (result is! Ok) return;
    _changeRow(ownerId, conversationId, (c) => c.read());
  }

  /// [markRead] for a moment nobody asked for it (leaving the chat): not while messages wait below the reading place.
  Future<void> markReadIfSeen(String conversationId) async {
    if (ref.read(readingUpProvider).contains(conversationId) &&
        (state.value?.any((c) => c.id == conversationId && c.unread > 0) ??
            false)) {
      return;
    }
    await markRead(conversationId);
  }

  /// Loads are numbered, so a late older answer deletes nothing.
  int _asked = 0;
  int _answered = 0;

  /// Reads now out.
  int _reading = 0;

  /// The newest read that said whether the list is behind.
  int _reported = 0;

  /// A live join asked by [build] or [catchUp] is still out.
  bool _joining = false;

  /// What the person did or what arrived while a read was out, with the number
  /// of the last read asked before it: put over every answer asked before.
  final _changes = <(int, List<Conversation> Function(List<Conversation>))>[];

  /// The one way a row changes here: shown at once, and kept from an older
  /// answer still out.
  void _change(List<Conversation> Function(List<Conversation> rows) change) {
    if (_reading > 0) _changes.add((_asked, change));
    final rows = state.value;
    if (rows == null) return;
    final next = change(rows);
    if (rows.isEmpty || identical(next, rows)) return;
    state = AsyncData(next);
    _scheduleSnapshotSave();
  }

  /// Nothing of one account touches another's list: work that waited or was
  /// sent in is compared with the account it was made under.
  bool _isCurrent(String? account) =>
      ref.mounted && ref.read(currentUserIdProvider) == account;

  void _changeRow(
    String? account,
    String id,
    Conversation Function(Conversation c) change,
  ) {
    if (!_isCurrent(account)) return;
    _change((rows) {
      final index = rows.indexWhere((c) => c.id == id);
      if (index < 0) return rows;
      final old = rows[index];
      final next = change(old);
      if (identical(next, old)) return rows;
      return [...rows]..[index] = next;
    });
  }

  Future<List<Conversation>> _load() async {
    final account = ref.read(currentUserIdProvider);
    final asked = ++_asked;
    _reading++;
    try {
      // Taken now, not when the answer lands (see [_purgeGone]); not awaited,
      // so the server is never asked late.
      final listed = {
        for (final c in state.value ?? const <Conversation>[]) c.id,
      };
      final kept = {..._hidden};
      final stored = phoneStoreOf(ref)
          ?.conversationIds()
          .catchError((Object _) => <String>{});
      final result = await ref.read(chatRepositoryProvider).conversations();
      // Another account's answer: nothing of it is used (every caller drops it).
      // Null is no account (the session is still loading), so nothing to mix.
      if (account != null && !_isCurrent(account)) {
        throw const NetworkFailure('account changed', retryable: true);
      }
      // Out of date: a load asked later has already answered. It changes nothing.
      if (asked < _answered) {
        final current = state;
        if (current is AsyncData<List<Conversation>> && !current.isLoading) {
          return current.value;
        }
        return await _load(); // nothing to show yet: ask again
      }
      // A refusal is not a failed ask: nothing to repeat.
      if (ref.mounted && asked > _reported) {
        _reported = asked;
        ref
            .read(behindProvider.notifier)
            .report(
              'list',
              ok: switch (result) {
                Err(:final failure) => failure is DeniedFailure,
                _ => true,
              },
            );
      }
      final list = switch (result) {
        Ok(:final value) => value,
        Err(:final failure) => throw failure,
      };
      // Only a list counts: after a newer failure an older answer still shows.
      _answered = asked;
      final Object repo = ref.read(chatRepositoryProvider);
      _purgeGone(
        list,
        repo is HiddenChatRepository ? repo.hiddenChats : null,
        listed: listed,
        kept: kept,
        stored: stored,
      );
      // A chat the member just deleted (undo still possible, or the delete is
      // on its way to the server) stays off the list until [forget].
      var shown = await _unlock([
        for (final c in list)
          if (!_hidden.contains(c.id)) c,
      ]);
      // What was done or arrived after this read was asked wins over it.
      for (final (mark, change) in _changes) {
        if (mark >= asked) shown = change(shown);
      }
      return shown;
    } finally {
      if (--_reading == 0) _changes.clear();
    }
  }

  /// [list] where a preview that is only the locked placeholder shows the readable text this phone holds for that message (own sent text, or a received one already opened). The placeholder stays when the phone has no readable copy. Local reads only; never throws.
  Future<List<Conversation>> _unlock(List<Conversation> list) async {
    final store = phoneStoreOf(ref);
    final at = <String, DateTime>{};
    for (var i = 0; i < list.length; i++) {
      final c = list[i];
      final text = c.lastMessage, when = c.lastMessageAt;
      if (text == null || when == null) continue;
      if (!isLockedPlaceholder(text)) {
        // A locked chat shows what this phone opened, not what the server says.
        if (store == null ||
            text == deletedPreviewText ||
            !await _lockedBy(c.id, when)) {
          continue;
        }
        list = [...list]..[i] = c.withLastMessage(lockedBodyPlaceholder);
      }
      at[c.id] = when;
    }
    if (store == null || at.isEmpty) return list;
    final readable = <String, String>{};
    for (final e in at.entries) {
      try {
        for (final m in await store.newest(e.key, limit: 5)) {
          if (m.createdAt.isAtSameMomentAs(e.value) &&
              m.deletion == null &&
              !isLockedPlaceholder(m.body)) {
            readable[e.key] = previewText(m);
            break;
          }
        }
      } catch (_) {
        // best effort: the placeholder stays
      }
    }
    if (readable.isEmpty) return list;
    return [
      for (final c in list)
        readable.containsKey(c.id) ? c.withLastMessage(readable[c.id]!) : c,
    ];
  }

  /// Whether [conversationId] held locked messages at [when].
  Future<bool> _lockedBy(String conversationId, DateTime when) async {
    try {
      final since = await ref
          .read(cipherChatMemoryProvider)
          ?.heldSince(conversationId);
      return since != null && when.isAfter(since);
    } catch (_) {
      return false;
    }
  }

  /// Re-reads the previews from the phone's own copies (no network): called when new readable text may have landed in the store.
  Future<void> unlockPreviews() async {
    final current = state.value;
    if (current == null || state.isLoading) return;
    final next = await _unlock(current);
    if (!ref.mounted || identical(next, current) || state.value != current) {
      return;
    }
    state = AsyncData(next);
    _scheduleSnapshotSave();
  }

  /// Unread here means received on this device: report it delivered, once per
  /// conversation per load.
  void _reportUnreadDelivered(List<Conversation> list) {
    for (final c in list) {
      if (c.unread > 0) _reportDelivered(c.id);
    }
  }

  /// Tells the server this device has received [conversationId]'s messages
  /// (up to [upTo]) so the sender's ticks reach two grey, even while the chat
  /// is closed. Fire-and-forget: a failure only delays a tick.
  void _reportDelivered(String conversationId, [DateTime? upTo]) {
    unawaited(
      ref
          .read(chatRepositoryProvider)
          .markDelivered(conversationId, upTo: upTo),
    );
  }

  Future<void> refresh() async {
    final ownerId = ref.read(currentUserIdProvider);
    final shown = state.asData?.value;
    state = const AsyncLoading();
    final next = await AsyncValue.guard(_load);
    if (!ref.mounted) return;
    if (ref.read(currentUserIdProvider) != ownerId) return;
    // A list already on screen stays on every failure but a refusal; the small
    // notice says it is old. With nothing on screen the error box reports it.
    if (next is AsyncError && shown != null && next.error is! DeniedFailure) {
      // What changed on the rows while the read was out (they stay usable) is
      // kept; [shown] only when nothing holds a value.
      state = AsyncData(state.value ?? shown);
      return;
    }
    if (next case AsyncData(:final value)) _reportUnreadDelivered(value);
    state = next;
    _saveCurrentIfData();
  }

  void _reportJoin(Result<Stream<Message>> opened) => ref
      .read(behindProvider.notifier)
      .report(
        'live',
        ok: switch (opened) {
          Err(:final failure) => failure is DeniedFailure,
          _ => true,
        },
      );

  /// One more ask while behind, joining the live channel again when it is gone.
  Future<void> askAgain() async {
    if (state.isLoading || _reading > 0) return;
    if (_live == null && !_joining) return catchUp();
    await reloadQuietly();
  }

  /// The app is visible again after being backgrounded, where the Realtime
  /// connection dies and nothing sent meanwhile is delivered: re-read the
  /// list at once, then join again and re-read once more to close the gap
  /// the join leaves. Skipped while a build is still loading (it is fresh).
  Future<void> catchUp() async {
    if (state.isLoading || !ref.mounted) return;
    final account = ref.read(currentUserIdProvider);
    final gen = ++_gen;
    final old = _live;
    _live = null;
    if (old != null) unawaited(old.cancel());
    await reloadQuietly();
    // Signed out, another member or a newer pass during the read: no join goes out.
    if (!ref.mounted || gen != _gen || !_isCurrent(account)) return;
    _joining = true;
    final Result<Stream<Message>> opened;
    try {
      opened = await ref.read(chatRepositoryProvider).incomingAll();
    } finally {
      _joining = false;
    }
    if (gen == _gen && ref.mounted) _reportJoin(opened);
    if (opened is! Ok<Stream<Message>>) return;
    if (gen != _gen || !ref.mounted) {
      unawaited(opened.value.listen((_) {}).cancel());
      return;
    }
    _live = opened.value.listen((message) {
      if (_isCurrent(account)) _apply(message);
    }, onError: (Object _) {});
    // ponytail: a message inserted during this last read can be missed; the
    // next resume or returning from a chat reads again.
    await reloadQuietly();
  }

  /// Re-reads without showing a spinner: the list on screen stays while the
  /// new one loads. A failed background re-read keeps the list as it was
  /// rather than replacing something correct with an error the member did
  /// not ask for; the small notice says it is old, and only while a list is
  /// on screen. If no list was ever loaded, the newest error replaces the
  /// old one.
  Future<void> reloadQuietly() async {
    final ownerId = ref.read(currentUserIdProvider);
    final next = await AsyncValue.guard(_load);
    if (!ref.mounted) return;
    if (ref.read(currentUserIdProvider) != ownerId) return;
    if (next is AsyncData<List<Conversation>>) {
      _reportUnreadDelivered(next.value);
      state = next;
    } else if (next is AsyncError<List<Conversation>> &&
        state is AsyncError<List<Conversation>>) {
      state = next;
    }
    _saveCurrentIfData();
  }

  /// A full load just finished (explicit [refresh] or a quiet re-read):
  /// saved right away, unlike a single live update, which is debounced by
  /// [_scheduleSnapshotSave] instead.
  ///
  /// Saves only when the session is settled (Allowed) AND this build's state
  /// is settled (AsyncData with isLoading=false), not carrying over a value
  /// from a previous build/owner.
  void _saveCurrentIfData() {
    if (ref.read(sessionControllerProvider).value is! Allowed) return;
    final ownerId = ref.read(currentUserIdProvider);
    final current = state;
    if (ownerId != null &&
        current is AsyncData<List<Conversation>> &&
        !current.isLoading) {
      _saveSnapshot(ownerId, current.value);
    }
  }

  /// Batches a save after a live update so a burst of incoming messages
  /// costs one disk write, not one per message. Checks the store is
  /// actually configured BEFORE scheduling: with nothing to save to (most
  /// tests, which never override [chatListSnapshotStoreProvider]) this must
  /// not leave a bare Timer running past the caller's own lifetime.
  void _scheduleSnapshotSave() {
    try {
      ref.read(chatListSnapshotStoreProvider);
    } catch (_) {
      return;
    }
    _snapshotDebounce?.cancel();
    _snapshotDebounce = Timer(const Duration(seconds: 2), _saveCurrentIfData);
  }

  /// Chats taken off the list for a delete that can still be undone, or that
  /// is on its way to the server. Kept out of every re-read until [forget].
  final _hidden = <String>{};

  /// Takes [ids] off the list in this frame. Nothing reaches the server.
  void hideLocally(Iterable<String> ids) {
    _hidden.addAll(ids);
    final list = state.value;
    if (list == null) return;
    state = AsyncData([
      for (final c in list)
        if (!_hidden.contains(c.id)) c,
    ]);
    _scheduleSnapshotSave();
  }

  /// Undo: puts [chats] back on the list, newest message first.
  void restoreLocally(List<Conversation> chats) {
    _hidden.removeAll([for (final c in chats) c.id]);
    final list = state.value;
    if (list == null) return;
    final next = [
      ...list,
      for (final c in chats)
        if (!list.any((x) => x.id == c.id)) c,
    ];
    // Conversations with no messages yet sort last.
    next.sort((a, b) {
      final at = a.lastMessageAt, bt = b.lastMessageAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
    state = AsyncData(next);
    _scheduleSnapshotSave();
  }

  /// Stops keeping [ids] off the list: their delete reached the server (or
  /// failed), so the next read tells the truth.
  void forget(Iterable<String> ids) {
    _hidden.removeAll(ids);
    // An older answer still out holds them; it must not bring them back.
    if (_reading > 0) {
      final gone = ids.toSet();
      _change((rows) {
        if (rows.any((c) => gone.contains(c.id))) {
          return rows.where((c) => !gone.contains(c.id)).toList();
        }
        return rows;
      });
    }
  }

  /// Opens the 1:1 conversation with [otherUserId], creating it if needed.
  Future<Result<String>> startWith(String otherUserId) async {
    final result = await ref
        .read(chatRepositoryProvider)
        .startDirectConversation(otherUserId);
    if (result is Ok<String> && ref.mounted) {
      await refresh();
    }
    return result;
  }

  /// Creates a group and shows it in the list.
  Future<Result<String>> startGroup({
    required String title,
    required List<String> memberIds,
  }) async {
    final result = await ref
        .read(chatRepositoryProvider)
        .startGroupConversation(title: title, memberIds: memberIds);
    if (result is Ok<String> && ref.mounted) {
      await refresh();
    }
    return result;
  }

  /// Sets or clears [conversationId]'s picture; any member may call this.
  /// Re-reads the list quietly on success, same as [markRead].
  Future<Result<void>> setGroupAvatar(
    String conversationId,
    PickedImage? image,
  ) async {
    final previous = (state.value ?? const <Conversation>[])
        .where((c) => c.id == conversationId)
        .firstOrNull
        ?.avatarPath;
    final result = await ref
        .read(chatRepositoryProvider)
        .setGroupAvatar(conversationId, image, previousPath: previous);
    if (result is Ok && ref.mounted) {
      await reloadQuietly();
    }
    return result;
  }

  /// [conversationId]'s settings as the list shows them now, or null when it
  /// is not listed.
  GroupSettings? settingsOf(String conversationId) =>
      (state.value ?? const <Conversation>[])
          .where((c) => c.id == conversationId)
          .firstOrNull
          ?.settings;

  /// Archives or unarchives [conversationId] for the signed-in member. The
  /// list changes at once (the swipe never waits on the network); a refusal
  /// puts the chat back and returns the [Err]. An archived chat stays
  /// archived when new messages arrive: [Conversation.withPreview] keeps the
  /// flag. Archiving also unpins the chat (the server does the same), and a
  /// refusal restores both.
  Future<Result<void>> setArchived(String conversationId, bool archived) async {
    final account = ref.read(currentUserIdProvider);
    final before = state.value
        ?.where((c) => c.id == conversationId)
        .firstOrNull;
    _changeRow(
      account,
      conversationId,
      (c) => archived
          ? c.withArchived(true).withPinned(false)
          : c.withArchived(false),
    );
    final result = await ref
        .read(chatArchiveRepositoryProvider)
        .setArchived(conversationId, archived);
    if (result is Err && ref.mounted && before != null) {
      _changeRow(
        account,
        conversationId,
        (c) => c.withArchived(before.archived).withPinned(before.pinned),
      );
    }
    return result;
  }

  /// Pins or unpins [conversationId] for the signed-in member. The list
  /// changes at once (a tap never waits on the network); the sixth pin is
  /// refused before anything changes, with [PinLimitFailure], and a refusal
  /// from the server puts the chat back and returns the [Err].
  Future<Result<void>> setPinned(String conversationId, bool pinned) async {
    final account = ref.read(currentUserIdProvider);
    final current = state.value;
    if (pinned &&
        current != null &&
        !current.any((c) => c.id == conversationId && c.pinned) &&
        current.where((c) => c.pinned).length >= maxPinnedChats) {
      return const Err(PinLimitFailure());
    }

    void mark(bool value) =>
        _changeRow(account, conversationId, (c) => c.withPinned(value));

    mark(pinned);
    final result = await ref
        .read(chatPinRepositoryProvider)
        .setChatPinned(conversationId, pinned);
    if (result is Err && ref.mounted) mark(!pinned);
    return result;
  }

  /// Marks [conversationId] unread by hand for the signed-in member. The list shows it at once (and saves it); a refusal from the server puts the chat back and returns the [Err]. Opening the chat later clears the mark ([markRead]). The unread count is not touched.
  Future<Result<void>> markUnread(String conversationId) async {
    final account = ref.read(currentUserIdProvider);
    void mark(bool value) =>
        _changeRow(account, conversationId, (c) => c.withMarkedUnread(value));

    // Marked unread by hand: a mark still owed would undo it.
    if (ref.read(openConversationProvider) == conversationId) {
      ref.read(behindProvider.notifier).report('read', ok: true);
    }
    mark(true);
    final result = await ref
        .read(chatMarkRepositoryProvider)
        .markChatUnread(conversationId);
    if (result is Err && ref.mounted) mark(false);
    return result;
  }

  /// Shows [messageId] (null: none) as [conversationId]'s pinned message at
  /// once, without a server call; the usual refreshes re-read the list.
  void applyPinnedMessage(
    String conversationId,
    String? messageId, {
    required String? account,
  }) => _changeRow(
    account,
    conversationId,
    (c) => c.withPinnedMessage(messageId),
  );

  /// [conversationId]'s pinned message id as the list shows it now, or null.
  String? pinnedMessageOf(String conversationId) =>
      (state.value ?? const <Conversation>[])
          .where((c) => c.id == conversationId)
          .firstOrNull
          ?.pinnedMessageId;

  /// Shows [next] as [conversationId]'s settings at once, without a server
  /// call: a switch flips the same frame. The list is re-read from the
  /// server by the usual refreshes.
  void applySettings(
    String conversationId,
    GroupSettings next, {
    required String? account,
  }) => _changeRow(account, conversationId, (c) => c.withSettings(next));
}

/// Erases what removed messages and deleted chats still have outside the database (the notes of [LeftoverStore]); a note keeps what could not be erased.
Future<void> _eraseLeftovers(Ref ref, MessageStore store) async {
  if (store is! LeftoverStore) return;
  final notes = store as LeftoverStore;
  try {
    final files = ref.read(deviceFilesProvider);
    final cache = ref.read(attachmentCacheProvider);
    for (final e in (await notes.leftovers()).entries) {
      final paths = <String>[];
      final ids = <String>[];
      for (final path in e.value.cachePaths) {
        try {
          await cache.remove(path);
          if (await cache.read(path) != null) paths.add(path);
        } catch (_) {
          paths.add(path);
        }
      }
      if (files is ErasableFiles) {
        for (final id in e.value.messageIds) {
          try {
            await (files as ErasableFiles).remove(id);
          } catch (_) {
            ids.add(id);
          }
        }
      }
      try {
        if (paths.isEmpty && ids.isEmpty) {
          await notes.leftoverErased(e.key);
        } else {
          await notes.leftoverKept(e.key, (messageIds: ids, cachePaths: paths));
        }
      } catch (_) {} // the note stays whole for the next start
    }
  } catch (_) {} // not erased: the note stays for the next start
}

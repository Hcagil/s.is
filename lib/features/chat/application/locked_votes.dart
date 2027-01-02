import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../crypto/application/key_directory_controller.dart';
import '../../crypto/domain/key_directory.dart';
import '../../crypto/domain/group_engine.dart';
import '../../crypto/domain/security_code_store.dart';
import '../../crypto/domain/session_engine.dart';
import '../domain/ballot_store.dart';
import '../domain/locked_vote_repository.dart';
import '../domain/message.dart';
import '../domain/poll_ballot.dart';
import '../domain/send_queue_store.dart';
import 'catch_up_mark.dart';
import 'chat_controllers.dart';
import 'group_locker.dart';
import 'open_queue.dart';
import 'peer_key_cache.dart';
import 'security_code_controller.dart';
import 'text_locker.dart';

/// The server side of locked polls; null until main wires it: locked polls then show without votes and take none.
final lockedVoteRepositoryProvider = Provider<LockedVoteRepository?>(
  (_) => null,
);

/// The ballots kept on the phone; null until main wires it.
final ballotStoreProvider = Provider<BallotStore?>((_) => null);

/// The one step that opens and casts ballots of locked polls.
final lockedVotesProvider = Provider<LockedVotes>((ref) {
  final votes = LockedVotes(
    me: () => ref.read(currentUserIdProvider),
    engine: () => ref.read(sessionEngineProvider),
    groups: () => ref.read(groupEngineProvider),
    isGroup: (id) async =>
        await ref
            .read(cipherChatMemoryProvider)
            ?.heldSince(groupHeldSlot(id)) !=
        null,
    isMember: (id, who) => ref.read(groupLockerProvider).isMember(id, who),
    onMissing: (session) => ref.read(groupLockerProvider).missing(session),
    store: () => ref.read(ballotStoreProvider),
    repository: () => ref.read(lockedVoteRepositoryProvider),
    lock: (conversationId, ballot, after) => ref
        .read(textLockerProvider)
        .lockBallot(
          conversationId: conversationId,
          ballot: ballot,
          after: after,
        ),
    // Always fresh: a ballot can be a pre-key message (as for reactions).
    peerKey: (id) => ref.read(peerKeyCacheProvider).get(id, fresh: true),
    queue: ref.read(openQueueProvider),
    mark: ref.read(catchUpMarkProvider),
    onHeld: () => ref.read(storeSyncProvider).run(),
  );
  ref.onDispose(votes.dispose);
  ref.listen(currentUserIdProvider, (_, _) => votes.reset());
  return votes;
});

/// Opens the peer's ballots, once each and only after that person's older messages (they share one Olm chain, see [CatchUpMark]), casts the member's own, and keeps both in the on-phone store: the screen reads nothing but that store.
class LockedVotes {
  LockedVotes({
    required this._me,
    required this._engine,
    this._groups = _noGroups,
    this._onMissing,
    this._isGroup = _never,
    this._isMember = _anyone,
    required this._store,
    required this._repository,
    required this._lock,
    required this._peerKey,
    required this._queue,
    required this._mark,
    required this._onHeld,
  });

  final String? Function() _me;
  static GroupEngine? _noGroups() => null;
  static Future<bool> _never(String _) async => false;
  static Future<bool?> _anyone(String _, String _) async => true;

  final SessionEngine? Function() _engine;
  final GroupEngine? Function() _groups;

  /// Told the session whose key a group's ballot waits for.
  final void Function(String sessionId)? _onMissing;

  /// Whether the phone holds that chat as a locked group.
  final Future<bool> Function(String conversationId) _isGroup;

  /// Whether that person is in the group; null when it cannot be told.
  final Future<bool?> Function(String conversationId, String userId) _isMember;
  final BallotStore? Function() _store;
  final LockedVoteRepository? Function() _repository;
  final Future<Result<QueuedCiphertext?>> Function(
    String conversationId,
    PollBallot ballot,
    GroupKeysStaleFailure? after,
  )
  _lock;
  final Future<Result<ClaimedKeys?>> Function(String userId) _peerKey;
  final OpenQueue _queue;
  final CatchUpMark _mark;
  final void Function() _onHeld;

  final _changes = StreamController<String>.broadcast();
  final _swept = StreamController<void>.broadcast();

  /// When each ballot that is not settled yet was first read.
  final _readAt = <String, int>{};

  /// Ballots waiting for a message catch-up that began after they were read.
  final _held = <String, LockedVote>{};

  /// A group's ballots whose key is not here yet.
  final _keyless = <String, LockedVote>{};

  /// Ballots used up without a result: tried once, never again.
  final _spent = <String>{};

  /// How often a ballot had no session or no keys to open it with. From [_enough] on it no longer holds back the ones after it; opening its chat still tries it.
  final _misses = <String, int>{};
  static const _enough = 3;

  static const _page = 200;

  /// A sweep starts this far back, so a row that committed late is not missed.
  static const _overlap = Duration(seconds: 5);
  bool _sweeping = false;
  bool _again = false;
  Future<void> _casts = Future.value();

  /// Message ids whose ballots changed on this phone.
  Stream<String> get changes => _changes.stream;

  /// Forgets what was kept for the previous member.
  void reset() {
    _readAt.clear();
    _held.clear();
    _keyless.clear();
    _spent.clear();
    _misses.clear();
  }

  void dispose() {
    unawaited(_changes.close());
    unawaited(_swept.close());
  }

  void _changed(String messageId) {
    if (!_changes.isClosed) _changes.add(messageId);
  }

  static String _hash(String ciphertext) =>
      sha256.convert(utf8.encode(ciphertext)).toString();

  /// Takes in [rows], oldest first. True for each one that is settled: it counts here, or never can. Never throws.
  Future<List<bool>> open(List<LockedVote> rows) {
    if (rows.isEmpty) return Future.value(const []);
    return _queue.run(low: true, () async {
      final keys = <String, Result<ClaimedKeys?>>{};
      final before = _held.length;
      final settled = <bool>[];
      for (final row in rows) {
        try {
          settled.add(await _openOne(row, keys));
        } catch (_) {
          settled.add(false);
        }
      }
      if (_held.length > before) _onHeld();
      return settled;
    });
  }

  Future<bool> _openOne(
    LockedVote row,
    Map<String, Result<ClaimedKeys?>> keys,
  ) async {
    final me = _me();
    final store = _store();
    if (me == null || store == null) return false;
    final hash = _hash(row.ciphertext);
    // The member's own row is never opened: it only tells which of the ballots kept here the server has.
    if (row.userId == me) {
      if (await store.accept(row.messageId, me, hash)) _changed(row.messageId);
      return true;
    }
    final slot = '${row.conversationId}:${row.messageId}:${row.userId}:$hash';
    bool done() {
      _readAt.remove(slot);
      _held.remove(slot);
      _keyless.remove(slot);
      return true;
    }

    bool missed() {
      final n = _misses[slot] = (_misses[slot] ?? 0) + 1;
      return n >= _enough;
    }

    if (_spent.contains(slot) ||
        await store.has(row.messageId, row.userId, hash)) {
      return done();
    }
    // In the engine's own transaction: the session never moves on without the ballot.
    final save = PlaintextSave.write((text) async {
      final ballot = decodePollBallot(
        text,
        messageId: row.messageId,
        userId: row.userId,
      );
      if (ballot == null) throw const MisplacedPlaintext();
      await store.put(ballot, conversationId: row.conversationId, sealed: hash);
    });
    bool taken(Result<String> result) {
      switch (result) {
        case Ok():
          // The store answers from now on; one it did not take is spent too.
          _spent.add(slot);
          _changed(row.messageId);
          return done();
        case Err(failure: UnreadableMessageFailure()):
          _spent.add(slot);
          return done();
        case Err(failure: SessionPendingFailure()):
          // Its session may still come with a message that waits itself.
          return missed();
        case Err():
          return false;
      }
    }

    if (row.olmType == groupOlmType) {
      // On no chain shared with anything else: nothing has to be opened before it.
      final groups = _groups();
      if (groups == null) return false;
      // In a poll without names nobody would see that a stranger voted.
      switch (await _isMember(row.conversationId, row.userId)) {
        case null:
          return false;
        case false:
          return done();
        case true:
      }
      final result = await groups.open(
        conversationId: row.conversationId,
        senderId: row.userId,
        ciphertext: row.ciphertext,
        save: save,
      );
      if (result case Err(failure: SessionPendingFailure())) {
        _keyless[slot] = row;
        final session = groupSessionOf(row.ciphertext);
        if (session != null) _onMissing?.call(session);
      }
      return taken(result);
    }
    // A group is locked with its own keys only.
    if (await _isGroup(row.conversationId)) return done();
    final engine = _engine();
    if (engine == null) return false;
    if (!_mark.covers(_readAt[slot] ??= _mark.stamp())) {
      _held[slot] = row;
      return false;
    }
    _held.remove(slot);
    final looked = keys[row.userId] ??= await _peerKey(row.userId);
    if (_me() != me) return false;
    final ClaimedKeys peerKey;
    switch (looked) {
      case Err():
        return false;
      case Ok(value: null):
        return missed();
      case Ok(:final value?):
        peerKey = value;
    }
    return taken(
      await engine.decrypt(
        peerUserId: row.userId,
        peerIdentityKey: peerKey.identityKey,
        ciphertext: row.ciphertext,
        olmType: row.olmType,
        save: save,
      ),
    );
  }

  /// Keys of groups came in: opens the ballots that waited for one.
  Future<void> openGroups() async {
    await open(_keyless.values.toList());
    if (!_swept.isClosed) _swept.add(null);
  }

  /// Reads the ballots of one chat again.
  Future<Result<void>> refresh(String conversationId) async {
    final repository = _repository();
    if (repository == null || _store() == null) {
      return const Err(DeniedFailure());
    }
    switch (await repository.votes(conversationId)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        await open(value);
        return const Ok(null);
    }
  }

  /// After each complete message catch-up: opens what waited for it, then takes in what changed in every chat since the last time, open on the screen or not, so a ballot does not outlive the keys that open it.
  Future<void> sweep() async {
    if (_sweeping) {
      _again = true;
      return;
    }
    _sweeping = true;
    try {
      do {
        _again = false;
        await open(_held.values.toList());
        if (!_swept.isClosed) _swept.add(null);
        await _takeNew();
      } while (_again);
    } catch (_) {
      // the store could not be written: the next sweep goes on from there
    } finally {
      _sweeping = false;
    }
  }

  Future<void> _takeNew() async {
    final repository = _repository();
    final store = _store();
    final me = _me();
    if (repository == null || store == null || me == null) return;
    var from = (await store.takenUntil())?.subtract(_overlap);
    while (true) {
      final read = await repository.changedSince(from, limit: _page);
      if (read is! Ok<List<LockedVote>> || _me() != me) return;
      final rows = read.value;
      final settled = await open(rows);
      final n = settled.takeWhile((s) => s).length;
      if (n > 0) await store.saveTakenUntil(rows[n - 1].updatedAt);
      if (n < rows.length || rows.length < _page) return;
      final next = rows.last.updatedAt;
      if (next == from) return;
      from = next;
    }
  }

  /// Waits (a few seconds at most) until no ballot of [messageId] is held back.
  Future<bool> _caughtUp(String messageId) async {
    bool waiting() => _held.values
        .followedBy(_keyless.values)
        .any((v) => v.messageId == messageId);
    if (!waiting()) return true;
    try {
      await _swept.stream
          .firstWhere((_) => !waiting())
          .timeout(const Duration(seconds: 8));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Sets the member's choice on the locked [poll] to exactly the positions [choices]; none retracts.
  Future<Result<void>> cast(Message poll, Set<int> choices) =>
      _next(() => _cast(poll, choices: choices));

  /// Closes the member's own locked [poll] for good, stating what [peer] had chosen by then, or the whole result in a group ([peer] null).
  Future<Result<void>> close(Message poll, String? peer) => _next(() async {
    if (poll.senderId != _me()) return const Err(DeniedFailure());
    // What the server already has of the peer counts: it is read first.
    final read = await refresh(poll.conversationId);
    if (read is Err<void>) return read;
    // A group's ballot may never open here (its key was made before this phone): it does not hold the closing up for good.
    if (!await _caughtUp(poll.id) && peer != null) {
      return Err(NetworkFailure.localized((s) => s.failGeneric));
    }
    return _cast(poll, closing: true, closeFor: peer);
  });

  /// One ballot at a time, in the order asked.
  Future<Result<void>> _next(Future<Result<void>> Function() job) {
    final done = _casts.then((_) async {
      try {
        return await job();
      } catch (_) {
        return const Err<void>(SessionStoreFailure());
      }
    });
    _casts = done;
    return done;
  }

  Future<Result<void>> _cast(
    Message poll, {
    Set<int>? choices,
    bool closing = false,
    String? closeFor,
  }) async {
    final me = _me();
    final store = _store();
    final repository = _repository();
    if (me == null || store == null || repository == null) {
      return const Err(DeniedFailure());
    }
    final said = await store.ofMessage(poll.id);
    if (said[poll.senderId]?.closed ?? false) {
      return closing ? const Ok(null) : const Err(PollClosedFailure());
    }
    final ballot = PollBallot(
      messageId: poll.id,
      userId: me,
      // The clock keeps it growing on a new phone, which knows no earlier one.
      seq: max(
        await store.lastSeq(poll.id, me) + 1,
        DateTime.now().millisecondsSinceEpoch,
      ),
      choices: choices ?? said[me]?.choices ?? const {},
      closed: closing,
      counted: closeFor == null
          ? const {}
          : said[closeFor]?.choices ?? const {},
      totals: closing && closeFor == null
          ? LockedPolls(
              me: me,
              group: true,
              ballots: {poll.id: said},
            ).totalsOf(poll)
          : null,
    );
    Future<Result<QueuedCiphertext?>> seal([GroupKeysStaleFailure? after]) =>
        _lock(poll.conversationId, ballot, after);
    final QueuedCiphertext locked;
    switch (await seal()) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        // The poll came locked: what is said about it never goes readable.
        return const Err(DeniedFailure());
      case Ok(:final value?):
        locked = value;
    }
    if (_me() != me) return const Err(DeniedFailure());
    var hash = '';
    final result = await sendWithFreshKeys<void>(
      locked,
      send: (now) async {
        if (_me() != me) return const Err(DeniedFailure());
        // The server refused the one before.
        if (hash.isNotEmpty) await store.drop(poll.id, me, hash);
        // Kept first: if the answer gets lost or the app dies, the server's row still says which ballot counts.
        hash = _hash(now.ciphertext);
        await store.put(
          ballot,
          conversationId: poll.conversationId,
          sealed: hash,
          tried: true,
        );
        Future<Result<void>> cast() =>
            repository.cast(poll.id, now.ciphertext, now.olmType);
        final sent = await cast();
        return switch (sent) {
          Err(failure: NetworkFailure(offline: true)) => cast(),
          _ => sent,
        };
      },
      again: seal,
    );
    switch (result) {
      case Ok():
        await store.accept(poll.id, me, hash);
      case Err(failure: NetworkFailure()):
        break; // it may have arrived
      case Err():
        await store.drop(poll.id, me, hash);
    }
    _changed(poll.id);
    return result;
  }
}

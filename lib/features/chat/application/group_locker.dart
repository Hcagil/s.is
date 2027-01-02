import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../crypto/application/key_directory_controller.dart';
import '../../crypto/domain/group_engine.dart';
import '../../crypto/domain/group_key_server.dart';
import '../../crypto/domain/key_directory.dart';
import '../../crypto/domain/security_code_store.dart';
import '../../crypto/domain/session_engine.dart';
import '../domain/message_opener.dart';
import '../domain/send_queue_store.dart';
import 'catch_up_mark.dart';
import 'chat_controllers.dart';
import 'locked_votes.dart';
import 'message_opener.dart';
import 'open_queue.dart';
import 'peer_key_cache.dart';
import 'security_code_controller.dart';
import 'text_locker.dart';

/// The group sessions on this phone and their server side; null until main wires them: groups then stay as they were.
final groupEngineProvider = Provider<GroupEngine?>((_) => null);
final groupKeyServerProvider = Provider<GroupKeyServer?>((_) => null);

/// Locks for groups, and passes their keys between phones.
final groupLockerProvider = Provider<GroupLocker>((ref) {
  ref.watch(currentUserIdProvider);
  final locker = GroupLocker(ref);
  ref.onDispose(locker._dispose);
  return locker;
});

/// Collects, asks for and hands out group keys after every complete message catch-up. Read once, for its side effect, from SisApp.
final groupKeysListenerProvider = Provider<void>((ref) {
  final locker = ref.watch(groupLockerProvider);
  final sub = ref
      .read(catchUpMarkProvider)
      .passes
      .listen((_) => unawaited(locker.exchange()));
  ref.onDispose(sub.cancel);
});

class GroupLocker {
  GroupLocker(this._ref);

  final Ref _ref;

  /// A session is replaced after this many messages or this long, so one stolen key opens no more than that.
  static const maxMessages = 100;
  static const maxAge = Duration(days: 7);

  /// How long a roster is trusted. The server refuses a message whose keys are out of date, so an old one costs a second try and nothing else.
  static const _rosterAge = Duration(minutes: 5);

  /// "Not locked yet" can change with the next message.
  static const _openAge = Duration(seconds: 30);

  final _rosters = <String, ({GroupRoster roster, DateTime at})>{};

  /// Phones whose keys were checked in this run: "member|identity|signing|signature".
  final _checked = <String>{};

  /// Sessions a message waits for.
  final _missing = <String>{};
  Future<void> _last = Future.value();
  Future<void>? _exchange;
  bool _again = false;
  bool _disposed = false;

  void _dispose() => _disposed = true;

  /// One at a time: two messages at once must not make two sessions.
  Future<T> _serial<T>(Future<T> Function() job) {
    final done = _last.then((_) => job());
    _last = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Forgets what is known of the members of [conversationId] (the server said it changed).
  void stale(String conversationId) => _rosters.remove(conversationId);

  /// Whether [userId] is a member of [conversationId] now; null when that cannot be told.
  Future<bool?> isMember(String conversationId, String userId) async {
    if (_off) return null;
    for (var again = false; ; again = true) {
      final roster = await _roster(conversationId);
      if (roster is! Ok<GroupRoster>) return null;
      final there = roster.value.members.any((m) => m.userId == userId);
      if (there || again) return there;
      stale(conversationId); // somebody new
    }
  }

  Future<Result<GroupRoster>> _roster(String conversationId) async {
    final kept = _rosters[conversationId];
    if (kept != null &&
        DateTime.now().difference(kept.at) <
            (kept.roster.lockable ? _rosterAge : _openAge)) {
      return Ok(kept.roster);
    }
    final asked = await _ref
        .read(groupKeyServerProvider)!
        .roster(conversationId);
    if (asked case Ok(:final value)) {
      _rosters[conversationId] = (roster: value, at: DateTime.now());
    }
    return asked;
  }

  /// Whether messages of the group [conversationId] are locked now. False: they go readable, as before. Err when that cannot be told, or when the server now says a group that held locked messages takes readable ones.
  Future<Result<bool>> locks(String conversationId) async {
    if (_ref.read(groupEngineProvider) == null ||
        _ref.read(groupKeyServerProvider) == null) {
      return const Ok(false);
    }
    var held = false;
    for (var again = false; ; again = true) {
      switch (await _roster(conversationId)) {
        case Err(:final failure):
          return Err(failure);
        case Ok(:final value) when value.lockable:
          return const Ok(true);
        case Ok():
      }
      final memory = _ref.read(cipherChatMemoryProvider);
      final Object opener = _ref.read(messageOpenerProvider);
      bool unwritten() =>
          opener is UnwrittenMarks && opener.unwritten(conversationId);
      try {
        held =
            held ||
            unwritten() ||
            await memory?.heldSince(conversationId) != null ||
            await memory?.heldSince(groupHeldSlot(conversationId)) != null ||
            unwritten();
      } catch (_) {
        return Err(
          NetworkFailure.localized(
            (s) => s.failEncryptionSetup,
            retryable: true,
          ),
        );
      }
      if (!held) return const Ok(false);
      // The server's word alone never opens a locked chat, but it may have been locked since it was asked.
      if (again) return const Err(PeerKeysMissingFailure());
      stale(conversationId);
    }
  }

  /// Locks [envelope] for every phone of the group. Ok(null): this group is not locked. [queued] keeps the locked bytes on the queue's own row [messageId]; [renew] takes a new session in any case; [refused] says the server just refused one for its keys.
  Future<Result<QueuedCiphertext?>> seal({
    required String conversationId,
    required String messageId,
    required String Function() envelope,
    bool queued = false,
    bool renew = false,
    bool refused = false,
  }) => _serial(() async {
    switch (await locks(conversationId)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: false):
        return const Ok(null);
      case Ok():
    }
    final me = _ref.read(currentUserIdProvider);
    final engine = _ref.read(groupEngineProvider);
    if (_disposed || me == null || engine == null) {
      return const Err(DeniedFailure());
    }
    final String session;
    switch (await _ready(
      engine,
      conversationId,
      me,
      renew: renew,
      refused: refused,
    )) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        session = value;
    }
    if (_disposed) return const Err(DeniedFailure());
    final locked = await engine.lock(
      conversationId,
      session,
      envelope(),
      queue: queued ? QueueTarget(me, messageId) : null,
    );
    // From now on nothing readable goes there, whatever the server says of it.
    if (!_disposed && locked is Ok<LockedText>) {
      await markPrivate(
        conversationId,
        _ref.read(cipherChatMemoryProvider),
        phoneStoreOf(_ref),
        group: true,
      );
    }
    if (_disposed) return const Err(DeniedFailure());
    return switch (locked) {
      Ok(:final value) => Ok(QueuedCiphertext(value.ciphertext, value.olmType)),
      Err(:final failure) => Err(failure),
    };
  });

  /// The id of a sending session whose key every phone of the group has, and nobody else: a new one when a member left, got new keys, or the old one is used up.
  Future<Result<String>> _ready(
    GroupEngine engine,
    String conversationId,
    String me, {
    bool renew = false,
    bool refused = false,
  }) async {
    final GroupRoster roster;
    switch (await _roster(conversationId)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        roster = value;
    }
    final phones = <String, ClaimedKeys>{};
    final now = <String, String?>{};
    for (final m in roster.members) {
      now[m.userId] = m.keys?.identityKey;
      final keys = m.keys;
      // An older app opens it once it is updated: it asks for the key then.
      if (keys == null || keys.lockLevel < lockLevelGroups) continue;
      if (await _trusts(m.userId, keys) case Err(:final failure)) {
        return Err(failure);
      }
      phones[m.userId] = keys;
    }
    GroupSending? sending;
    switch (await engine.sending(conversationId)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        sending = value;
    }
    final usable =
        !renew &&
        sending != null &&
        sending.announced &&
        sending.sent < maxMessages &&
        DateTime.now().difference(sending.madeAt).abs() < maxAge &&
        sending.handed.entries.every(
          (e) =>
              now.containsKey(e.key) &&
              (now[e.key] == null || now[e.key] == e.value),
        );
    if (!usable) {
      switch (await engine.start(conversationId, me)) {
        case Err(:final failure):
          return Err(failure);
        case Ok(:final value):
          sending = value;
      }
    }
    final session = sending;
    var to = {
      for (final e in phones.entries)
        if (session.handed[e.key] != e.value.identityKey) e.key: e.value,
    };
    // This phone thinks everybody has the key and the server says no: it passed over somebody who was out of the group for a moment. Everybody gets it once more.
    if (to.isEmpty && refused) to = phones;
    if (to.isEmpty && session.announced) return Ok(session.sessionId);
    final shares = <GroupKeyShare>[];
    if (to.isNotEmpty) {
      final String key;
      switch (await engine.keyFrom(session.sessionId, null)) {
        case Ok(:final value?):
          key = value;
        default:
          return const Err(SessionStoreFailure());
      }
      final own = await engine.makerOf(session.sessionId);
      if (own == null) return const Err(SessionStoreFailure());
      final words = _shareOf(
        session.sessionId,
        conversationId,
        me,
        own.signingKey,
        key,
      );
      for (final e in to.entries) {
        final sealed = await _ref
            .read(textLockerProvider)
            .lockForPhone(e.key, e.value, words);
        if (_disposed) return const Err(DeniedFailure());
        switch (sealed) {
          case Err(:final failure):
            return Err(failure);
          case Ok(:final value):
            shares.add(
              GroupKeyShare(
                userId: e.key,
                identityKey: e.value.identityKey,
                ciphertext: value.ciphertext,
                olmType: value.olmType,
              ),
            );
        }
      }
    }
    final server = _ref.read(groupKeyServerProvider)!;
    final told = session.announced
        ? await server.share(session.sessionId, shares)
        : await server.start(
            conversationId: conversationId,
            sessionId: session.sessionId,
            signature: session.signature,
            shares: shares,
          );
    if (told case Err(:final failure)) {
      stale(conversationId);
      return Err(failure);
    }
    final noted = await engine.handedOut(session.sessionId, {
      for (final e in to.entries) e.key: e.value.identityKey,
    });
    return switch (noted) {
      Ok() => Ok(session.sessionId),
      Err(:final failure) => Err(failure),
    };
  }

  static String _shareOf(
    String session,
    String conversation,
    String maker,
    String signingKey,
    String key,
  ) => jsonEncode({
    'v': 1,
    'gs': session,
    'g': conversation,
    'u': maker,
    'sk': signingKey,
    'k': key,
  });

  /// Whether a key may be locked for [keys] of [userId]: the phone signed them, and a person whose code was compared has no undecided new ones.
  Future<Result<void>> _trusts(String userId, ClaimedKeys keys) async {
    final slot =
        '$userId|${keys.identityKey}|${keys.signingKey}|${keys.deviceSignature}';
    if (!_checked.contains(slot)) {
      final checker = _ref.read(keyEngineProvider);
      if (checker == null || !await checker.verifyDevice(userId, keys)) {
        return const Err(DeviceKeysFailure());
      }
      _checked.add(slot);
    }
    final guard = _ref.read(sendGuardProvider);
    if (guard == null) return const Ok(null);
    switch (await guard.mayLockFor(
      userId,
      VerifiedKeys(curve25519: keys.identityKey, ed25519: keys.signingKey),
    )) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: true):
        return const Ok(null);
      case Ok():
        _ref.invalidate(keyChangeProvider(userId));
        _ref.invalidate(securityCodeProvider(userId));
        return const Err(PeerKeysChangedFailure());
    }
  }

  /// A message waits for the key of [sessionId]: it is collected, or asked for.
  void missing(String sessionId) {
    if (!_missing.add(sessionId)) return;
    unawaited(exchange());
  }

  /// Takes in the keys waiting on the server, asks for those still missing, and answers what other phones ask. One run at a time; a call during a run makes it run once more. Never throws.
  Future<void> exchange() {
    if (_exchange != null) {
      _again = true;
      return _exchange!;
    }
    return _exchange = () async {
      try {
        do {
          _again = false;
          await _collect();
          await _ask();
          await _answer();
        } while (_again && !_disposed);
      } catch (_) {
        // offline, or the member changed: the next catch-up does it
      } finally {
        _exchange = null;
      }
    }();
  }

  bool get _off =>
      _disposed ||
      _ref.read(currentUserIdProvider) == null ||
      _ref.read(groupEngineProvider) == null ||
      _ref.read(groupKeyServerProvider) == null ||
      _ref.read(sessionEngineProvider) == null;

  Future<void> _collect() async {
    if (_off) return;
    final server = _ref.read(groupKeyServerProvider)!;
    final waiting = await server.waiting();
    if (_disposed || waiting is! Ok<List<WaitingGroupKey>>) return;
    if (waiting.value.isEmpty) return;
    if (!await _olderMessagesOpen()) return;
    final settled = <WaitingGroupKey>[];
    for (final key in waiting.value) {
      if (_disposed) return;
      final took = await _take(key);
      if (took == null) continue; // could not be tried now: it stays there
      settled.add(key);
      if (took) _missing.remove(key.sessionId);
    }
    if (settled.isEmpty || _disposed) return;
    await server.done(settled);
    if (_disposed) return;
    await _ref.read(messageOpenerProvider).openGroups();
    // Reactions that waited for a key are read again.
    if (_ref.exists(reactionsProvider)) _ref.invalidate(reactionsProvider);
    await _ref.read(lockedVotesProvider).openGroups();
  }

  /// A key travels on the same Olm chain as private messages, which keeps only its last 40 skipped keys: every private message sent before it is opened first (see [CatchUpMark]).
  Future<bool> _olderMessagesOpen() async {
    final mark = _ref.read(catchUpMarkProvider);
    final read = mark.stamp();
    final pass = mark.passes
        .firstWhere((_) => mark.covers(read))
        .then((_) => true)
        .timeout(const Duration(seconds: 30), onTimeout: () => false);
    unawaited(_ref.read(storeSyncProvider).run());
    return await pass && !_disposed;
  }

  /// True: stored. False: it is no use, and a new one may be asked for. Null: not now.
  Future<bool?> _take(WaitingGroupKey w) async {
    // Only the maker's own word counts for whose session it is.
    if (w.fromUser != w.senderId) return false;
    final looked = await _ref
        .read(peerKeyCacheProvider)
        .get(w.fromUser, fresh: true);
    final ClaimedKeys from;
    switch (looked) {
      case Ok(:final value?):
        from = value;
      case Ok():
        return false;
      case Err():
        return null;
    }
    if (_off) return null;
    // A person whose code was compared and who has new keys now: not before the member decided.
    final guard = _ref.read(sendGuardProvider);
    if (guard != null) {
      final may = await guard.mayLockFor(
        w.fromUser,
        VerifiedKeys(curve25519: from.identityKey, ed25519: from.signingKey),
      );
      if (may is! Ok<bool>) return null;
      if (!may.value) {
        _ref.invalidate(keyChangeProvider(w.fromUser));
        _ref.invalidate(securityCodeProvider(w.fromUser));
        return null;
      }
    }
    if (_off) return null;
    if (w.olmType == 0) {
      await _ref.read(messageOpenerProvider).openWaiting(w.fromUser);
    }
    if (_off) return null;
    final engine = _ref.read(groupEngineProvider)!;
    var stored = false;
    final opened = await _ref
        .read(openQueueProvider)
        .run(
          () => _ref
              .read(sessionEngineProvider)!
              .decrypt(
                peerUserId: w.fromUser,
                peerIdentityKey: from.identityKey,
                ciphertext: w.ciphertext,
                olmType: w.olmType,
                // In the same transaction: the chain never moves on without the key.
                save: PlaintextSave.write((text) async {
                  final key = _read(text, w, from);
                  if (key == null) throw const MisplacedPlaintext();
                  stored = await engine.keep(key) is Ok<void>;
                }),
              ),
        );
    return switch (opened) {
      Ok() => stored,
      Err(failure: SessionPendingFailure() || UnreadableMessageFailure()) =>
        false,
      Err() => null,
    };
  }

  /// The key in an opened share; null when it says anything but what the server said of it. The maker hands it out in person: what is inside came over their own Olm session, signed with the key of the phone they are on.
  static GroupKey? _read(String text, WaitingGroupKey w, ClaimedKeys from) {
    try {
      final map = jsonDecode(text) as Map<String, dynamic>;
      if (map['v'] != 1 ||
          map['gs'] != w.sessionId ||
          map['g'] != w.conversationId ||
          map['u'] != w.senderId ||
          map['sk'] != w.signingKey ||
          w.fromUser != w.senderId ||
          w.signingKey != from.signingKey) {
        return null;
      }
      return GroupKey(
        sessionId: w.sessionId,
        conversationId: w.conversationId,
        senderId: w.senderId,
        signingKey: w.signingKey,
        signature: w.signature,
        key: map['k'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _ask() async {
    if (_off || _missing.isEmpty) return;
    final ids = _missing.take(500).toList();
    // An unanswered ask stands on the server; the rows ask again when they are opened again.
    _missing.removeAll(ids);
    await _ref.read(groupKeyServerProvider)!.want(ids);
  }

  Future<void> _answer() async {
    if (_off) return;
    final server = _ref.read(groupKeyServerProvider)!;
    final asked = await server.requests();
    if (asked is! Ok<List<GroupKeyRequest>>) return;
    asked.value.map((r) => r.conversationId).toSet().forEach(stale);
    for (final r in asked.value) {
      if (_off) return;
      await _serial(() => _hand(server, r));
    }
  }

  /// Hands one key to the phone that asked. A member gets a key once: whoever claims to be them with new keys is not given what was said before (that is what the member's own backup is for).
  Future<void> _hand(GroupKeyServer server, GroupKeyRequest r) async {
    final engine = _ref.read(groupEngineProvider);
    if (_disposed || engine == null) return;
    if (r.senderId != _ref.read(currentUserIdProvider)) return;
    final maker = await engine.makerOf(r.sessionId);
    final handed = await engine.handedTo(r.sessionId);
    if (maker == null || handed == null) return;
    final had = handed[r.userId];
    if (had != null && had != r.keys.identityKey) return;
    // The group as this phone knows the session, and only its members.
    final roster = await _roster(maker.conversationId);
    if (r.conversationId != maker.conversationId ||
        roster is! Ok<GroupRoster> ||
        !roster.value.members.any(
          (m) =>
              m.userId == r.userId && m.keys?.identityKey == r.keys.identityKey,
        )) {
      return;
    }
    if (await _trusts(r.userId, r.keys) is Err) return;
    final key = await engine.keyFrom(r.sessionId, r.first);
    if (key is! Ok<String?> || key.value == null || _disposed) return;
    final sealed = await _ref
        .read(textLockerProvider)
        .lockForPhone(
          r.userId,
          r.keys,
          _shareOf(
            r.sessionId,
            r.conversationId,
            r.senderId,
            maker.signingKey,
            key.value!,
          ),
          // It got this key and could not open it: their Olm session is broken.
          fresh: had != null,
        );
    if (sealed is! Ok<LockedText> || _disposed) return;
    final told = await server.share(r.sessionId, [
      GroupKeyShare(
        userId: r.userId,
        identityKey: r.keys.identityKey,
        ciphertext: sealed.value.ciphertext,
        olmType: sealed.value.olmType,
      ),
    ]);
    if (told is Ok<void>) {
      await engine.handedOut(r.sessionId, {r.userId: r.keys.identityKey});
    }
  }
}

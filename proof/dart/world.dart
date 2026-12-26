// The world the explorer runs the app's decision code in: the app's own
// TextLocker, GroupLocker, PeerKeyCache and key directory controller, wired
// through Riverpod as main.dart wires them. Around them, symbolic stand-ins:
// keys and signatures are strings that only the holder of a key can make,
// the engines keep the state the real ones keep, and the server answers
// whatever the explorer says. Every call that leaves the phone is recorded.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/catch_up_mark.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_opener.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/group_key_server.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/key_engine.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';
import 'package:sis/features/crypto/domain/session_engine.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../test/support/fakes.dart';
import '../../test/support/key_directory_fakes.dart';

const me = 'ben';

/// Symbolic signatures: only the holder of [key] makes sig(key, text).
String sig(String key, String text) => 'sig[$key]($text)';

/// One phone's keys; [n] tells phones of the same user apart.
ClaimedKeys phone(String user, int n, {int level = lockLevelGroups}) {
  final ik = 'ik-$user-$n', sk = 'sk-$user-$n';
  return ClaimedKeys(
    identityKey: ik,
    signingKey: sk,
    deviceSignature: sig(sk, deviceStatement(user, ik, sk)),
    oneTimeKey: 'otk-$user-$n',
    isFallback: false,
    lockLevel: level,
  );
}

final myKeys = phone(me, 1);

class SymKeyEngine implements KeyEngine {
  @override
  Future<bool> verifyDevice(String userId, ClaimedKeys keys) async =>
      keys.deviceSignature ==
      sig(
        keys.signingKey,
        deviceStatement(userId, keys.identityKey, keys.signingKey),
      );

  @override
  Future<KeyAccount> create() => throw UnimplementedError();

  @override
  Future<KeyAccount> restore(String pickle, List<int> key) =>
      throw UnimplementedError();
}

class SymDirectory implements KeyDirectory {
  final keys = <String, ClaimedKeys>{};

  @override
  Future<Result<ClaimedKeys?>> identity(String userId) async =>
      Ok(keys[userId]);

  @override
  Future<Result<ClaimedKeys?>> claim(String userId) async => Ok(keys[userId]);

  @override
  Future<Result<int>> publish({
    required String identityKey,
    required String signingKey,
    required String deviceSignature,
    required List<String> oneTimeKeys,
    String? fallbackKey,
  }) async => const Ok(0);

  @override
  Future<Result<void>> setLockLevel(int level) async => const Ok(null);

  @override
  Future<Result<PublishedStatus?>> status() async => const Ok(null);
}

/// One text this phone locked with Olm.
typedef OlmLock = ({String peer, String identityKey, String text});

class SymSessionEngine implements SessionEngine {
  /// peer -> identity keys a session is stored for.
  final sessions = <String, Set<String>>{};
  final locks = <OlmLock>[];

  @override
  Future<bool> hasSession(String peerUserId) async =>
      sessions[peerUserId]?.isNotEmpty ?? false;

  @override
  Future<Result<String>> createOutbound(
    String peerUserId,
    ClaimedKeys keys,
  ) async {
    sessions[peerUserId] = {keys.identityKey};
    return Ok('s-$peerUserId-${keys.identityKey}');
  }

  @override
  Future<Result<LockedText>> encrypt(
    String peerUserId,
    String plaintext, {
    required String peerIdentityKey,
    PlaintextSave? save,
    QueueTarget? queue,
  }) async {
    if (!(sessions[peerUserId]?.contains(peerIdentityKey) ?? false)) {
      return const Err(SessionPendingFailure());
    }
    locks.add((peer: peerUserId, identityKey: peerIdentityKey, text: plaintext));
    return Ok(
      LockedText(
        ciphertext: 'olm>$peerUserId@$peerIdentityKey:${locks.length}',
        olmType: 1,
        sessionId: 's-$peerUserId',
      ),
    );
  }

  /// A message to this phone from the holder of [fromIdentity].
  static String sealFrom(String fromIdentity, String text) =>
      'olm<$fromIdentity:${base64.encode(utf8.encode(text))}';

  @override
  Future<Result<String>> decrypt({
    required String peerUserId,
    required String peerIdentityKey,
    required String ciphertext,
    required int olmType,
    PlaintextSave? save,
  }) async {
    final head = 'olm<$peerIdentityKey:';
    if (!ciphertext.startsWith(head)) {
      return const Err(UnreadableMessageFailure());
    }
    final text = utf8.decode(base64.decode(ciphertext.substring(head.length)));
    (sessions[peerUserId] ??= {}).add(peerIdentityKey);
    await save?.writer?.call(text);
    return Ok(text);
  }

  @override
  Future<Result<String>> createInbound({
    required String peerUserId,
    required String peerIdentityKey,
    required String ciphertext,
    required int olmType,
    PlaintextSave? save,
  }) => decrypt(
    peerUserId: peerUserId,
    peerIdentityKey: peerIdentityKey,
    ciphertext: ciphertext,
    olmType: olmType,
    save: save,
  );
}

/// One message this phone locked for a group, with whom its session had been handed to then.
typedef GroupLock = ({
  String conversationId,
  String sessionId,
  int index,
  DateTime madeAt,
  Map<String, String> handed,
});

class _Out {
  _Out(this.sessionId, this.signature, this.madeAt);
  final String sessionId;
  final String signature;
  DateTime madeAt;
  int sent = 0;
  bool announced = false;
}

class _In {
  _In(this.c, this.u, this.k, this.signature, this.first, this.to);
  final String c, u, k, signature;
  int first;
  final Map<String, String>? to;
}

/// The group engine's contract (lib/features/crypto/domain/group_engine.dart)
/// with symbolic keys: a key "key:<session>@<index>" opens that session from
/// the index on.
class SymGroupEngine implements GroupEngine {
  final _out = <String, _Out>{};
  final _in = <String, _In>{};
  final locks = <GroupLock>[];
  final starts = <String>[];
  final kept = <GroupKey>[];
  int _n = 0;

  /// Makes the sending session of [conversationId] [age] older.
  void age(String conversationId, Duration age) =>
      _out[conversationId]?.madeAt = _out[conversationId]!.madeAt.subtract(age);

  @override
  Future<Result<GroupSending?>> sending(String conversationId) async {
    final o = _out[conversationId];
    if (o == null) return const Ok(null);
    return Ok(
      GroupSending(
        sessionId: o.sessionId,
        signature: o.signature,
        madeAt: o.madeAt,
        sent: o.sent,
        handed: Map.of(_in[o.sessionId]!.to!),
        announced: o.announced,
      ),
    );
  }

  @override
  Future<Result<GroupSending>> start(String conversationId, String me) async {
    final id = 'gs${++_n}';
    final signature = sig(
      myKeys.signingKey,
      groupSessionStatement(me, conversationId, id),
    );
    _out[conversationId] = _Out(id, signature, DateTime.now());
    _in[id] = _In(conversationId, me, myKeys.signingKey, signature, 0, {});
    starts.add(id);
    return Ok((await sending(conversationId) as Ok<GroupSending?>).value!);
  }

  @override
  Future<Result<void>> handedOut(
    String sessionId,
    Map<String, String> phones,
  ) async {
    final own = _in[sessionId];
    if (own == null) return const Err(SessionStoreFailure());
    if (own.to == null) return const Ok(null);
    own.to!.addAll(phones);
    final o = _out[own.c];
    if (o != null && o.sessionId == sessionId) o.announced = true;
    return const Ok(null);
  }

  @override
  Future<Result<LockedText>> lock(
    String conversationId,
    String sessionId,
    String plaintext, {
    QueueTarget? queue,
  }) async {
    final o = _out[conversationId];
    if (o == null || o.sessionId != sessionId || !o.announced) {
      return const Err(SessionPendingFailure());
    }
    locks.add((
      conversationId: conversationId,
      sessionId: sessionId,
      index: o.sent,
      madeAt: o.madeAt,
      handed: Map.of(_in[sessionId]!.to!),
    ));
    final text = '$sessionId:${o.sent++}';
    return Ok(
      LockedText(
        ciphertext: text,
        olmType: groupOlmType,
        sessionId: sessionId,
      ),
    );
  }

  static int? _index(String ciphertext) =>
      int.tryParse(ciphertext.substring(ciphertext.indexOf(':') + 1));

  @override
  Future<Result<String?>> keyFrom(String sessionId, String? fromMessage) async {
    final of = _in[sessionId];
    if (of == null) return const Ok(null);
    if (fromMessage != null) {
      final i = groupSessionOf(fromMessage) == sessionId
          ? _index(fromMessage)
          : null;
      if (i == null || i < of.first) return const Ok(null);
      return Ok('key:$sessionId@$i');
    }
    final o = _out[of.c];
    if (o == null || o.sessionId != sessionId) return const Ok(null);
    return Ok('key:$sessionId@${o.sent}');
  }

  @override
  Future<Map<String, String>?> handedTo(String sessionId) async {
    final to = _in[sessionId]?.to;
    return to == null ? null : Map.of(to);
  }

  @override
  Future<({String senderId, String conversationId, String signingKey})?>
  makerOf(String sessionId) async {
    final of = _in[sessionId];
    return of == null
        ? null
        : (senderId: of.u, conversationId: of.c, signingKey: of.k);
  }

  @override
  Future<Result<void>> keep(GroupKey key) async {
    const bad = Err<void>(UnreadableMessageFailure());
    if (key.signature !=
        sig(
          key.signingKey,
          groupSessionStatement(key.senderId, key.conversationId, key.sessionId),
        )) {
      return bad;
    }
    final m = RegExp(r'^key:(.+)@(\d+)$').firstMatch(key.key);
    if (m == null || m.group(1) != key.sessionId) return bad;
    final first = int.parse(m.group(2)!);
    final of = _in[key.sessionId];
    if (of != null) {
      if (of.c != key.conversationId || of.u != key.senderId) return bad;
      if (first < of.first) of.first = first;
      kept.add(key);
      return const Ok(null);
    }
    _in[key.sessionId] = _In(
      key.conversationId,
      key.senderId,
      key.signingKey,
      key.signature,
      first,
      null,
    );
    kept.add(key);
    return const Ok(null);
  }

  @override
  Future<Result<String>> open({
    required String conversationId,
    required String senderId,
    required String ciphertext,
    PlaintextSave? save,
  }) async {
    final id = groupSessionOf(ciphertext);
    final i = _index(ciphertext);
    if (id == null || i == null) return const Err(UnreadableMessageFailure());
    final of = _in[id];
    if (of == null || i < of.first) return const Err(SessionPendingFailure());
    if (of.c != conversationId || of.u != senderId) {
      return const Err(UnreadableMessageFailure());
    }
    return Ok('text of $id at $i');
  }
}

/// One key share as this phone sent it to the server.
typedef SentShare = ({String sessionId, String userId, String identityKey});

class SymKeyServer implements GroupKeyServer {
  GroupRoster members = const GroupRoster(
    lockable: true,
    locked: true,
    members: [],
  );
  final waitingKeys = <WaitingGroupKey>[];
  final asked = <GroupKeyRequest>[];
  final sent = <SentShare>[];
  final announced = <String>[];

  void _record(String session, List<GroupKeyShare> shares) {
    for (final s in shares) {
      sent.add((sessionId: session, userId: s.userId, identityKey: s.identityKey));
    }
  }

  @override
  Future<Result<GroupRoster>> roster(String conversationId) async =>
      Ok(members);

  @override
  Future<Result<void>> start({
    required String conversationId,
    required String sessionId,
    required String signature,
    required List<GroupKeyShare> shares,
  }) async {
    announced.add(sessionId);
    _record(sessionId, shares);
    return const Ok(null);
  }

  @override
  Future<Result<void>> share(
    String sessionId,
    List<GroupKeyShare> shares,
  ) async {
    _record(sessionId, shares);
    return const Ok(null);
  }

  @override
  Future<Result<List<WaitingGroupKey>>> waiting() async =>
      Ok(List.of(waitingKeys));

  @override
  Future<Result<void>> done(List<WaitingGroupKey> keys) async {
    waitingKeys.removeWhere(keys.contains);
    return const Ok(null);
  }

  @override
  Future<Result<void>> want(List<String> sessionIds) async => const Ok(null);

  @override
  Future<Result<List<GroupKeyRequest>>> requests() async {
    final out = List.of(asked);
    asked.clear();
    return Ok(out);
  }
}

/// The on-phone memory: security codes, locked chats, chat partners and the
/// send guard, as lib/features/crypto/data/drift_security_code_store.dart
/// keeps them, without a file.
class SymMemory
    implements
        SecurityCodeStore,
        CipherChatMemory,
        ChatPartnerMemory,
        SendGuardStore {
  SymMemory(this.sessions);
  final SymSessionEngine sessions;
  final held = <String, DateTime>{};
  final verifiedKeys = <String, VerifiedKeys>{};
  final changes = <String, KeyChange>{};
  final waits = <String>{};
  final partners = <String, String>{};

  @override
  Future<DateTime?> heldSince(String conversationId) async =>
      held[conversationId];

  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    final had = held[conversationId];
    if (had == null || at.isBefore(had)) held[conversationId] = at;
  }

  @override
  Future<Result<bool>> isWith(
    String conversationId,
    String userId, {
    bool remember = false,
  }) async {
    if (remember) partners.putIfAbsent(conversationId, () => userId);
    return Ok((partners[conversationId] ?? userId) == userId);
  }

  @override
  Future<Result<bool>> everLocked(String peerUserId, String conversationId) async =>
      Ok(
        await sessions.hasSession(peerUserId) ||
            held.containsKey(conversationId) ||
            verifiedKeys.containsKey(peerUserId) ||
            changes.containsKey(peerUserId) ||
            waits.contains(peerUserId),
      );

  @override
  Future<Result<bool>> mayLockFor(
    String peerUserId,
    VerifiedKeys current,
  ) async {
    if (waits.contains(peerUserId)) return const Ok(false);
    final v = verifiedKeys[peerUserId];
    if (v == null ||
        (v.curve25519 == current.curve25519 && v.ed25519 == current.ed25519)) {
      return const Ok(true);
    }
    changes[peerUserId] = KeyChange(at: DateTime.now(), wasVerified: true);
    waits.add(peerUserId);
    verifiedKeys.remove(peerUserId);
    return const Ok(false);
  }

  @override
  Future<bool> waitsForDecision(String peerUserId) async =>
      waits.contains(peerUserId);

  @override
  Future<void> acceptNewKeys(String peerUserId) async =>
      waits.remove(peerUserId);

  @override
  Future<OwnKeys?> ownKeys() async =>
      OwnKeys(curve25519: myKeys.identityKey, ed25519: myKeys.signingKey);

  @override
  Future<String?> sessionPeerKey(String peerUserId) async =>
      sessions.sessions[peerUserId]?.first;

  @override
  Future<VerifiedKeys?> verified(String peerUserId) async =>
      verifiedKeys[peerUserId];

  @override
  Future<void> markVerified(String peerUserId, VerifiedKeys keys) async =>
      verifiedKeys[peerUserId] = keys;

  @override
  Future<void> clearVerified(String peerUserId) async =>
      verifiedKeys.remove(peerUserId);

  @override
  Future<KeyChange?> keyChange(String peerUserId) async => changes[peerUserId];
}

class _NoOpener implements MessageOpener {
  @override
  Future<List<Message>> open(List<Message> rows, {bool fresh = false}) async =>
      rows;
  @override
  Stream<Message> get reopened => const Stream.empty();
  @override
  void forget(String id) {}
  @override
  Future<void> openWaiting(String peerUserId) async {}
  @override
  Future<void> openGroups() async {}
}

class _QuietSync extends StoreSyncController {
  _QuietSync(super.ref, this._mark);
  final CatchUpMark _mark;
  @override
  Future<void> run() async => _mark.passDone(_mark.stamp());
}

Member member(String id) => Member(userId: id, displayName: id);

/// One phone (ben's) and the server around it.
class World {
  World() {
    c = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(
          () => DrivenSession(Allowed(member(me))),
        ),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        keyEngineProvider.overrideWithValue(SymKeyEngine()),
        keyDirectoryProvider.overrideWithValue(dir),
        sessionEngineProvider.overrideWithValue(olm),
        groupEngineProvider.overrideWithValue(groups),
        groupKeyServerProvider.overrideWithValue(server),
        securityCodeStoreProvider.overrideWithValue(memory),
        sendGuardProvider.overrideWithValue(memory),
        cipherChatMemoryProvider.overrideWithValue(memory),
        messageOpenerProvider.overrideWithValue(_NoOpener()),
        catchUpMarkProvider.overrideWithValue(mark),
        storeSyncProvider.overrideWith((ref) => _QuietSync(ref, mark)),
      ],
    );
  }

  final chat = ChatFake(self: me);
  final dir = SymDirectory();
  final olm = SymSessionEngine();
  final groups = SymGroupEngine();
  final server = SymKeyServer();
  late final memory = SymMemory(olm);
  final mark = CatchUpMark();
  late final ProviderContainer c;

  Future<void> ready() async {
    await c.read(sessionControllerProvider.future);
    c.listen(currentUserIdProvider, (_, _) {});
  }

  /// The server's list of chats; the phone reads it again.
  void list(List<Conversation> chats) {
    chat.conversationsResult = Ok(chats);
    c.invalidate(conversationListProvider);
  }

  void dispose() => c.dispose();
}

/// Runs [body] with timers of the app (backoffs, retries) never firing late.
Future<T> settled<T>(Future<T> Function() body) => body();

/// Helper for the server's share of a key, sealed for this phone.
WaitingGroupKey shareFor({
  required String sessionId,
  required String chat,
  required String maker,
  required ClaimedKeys signer,
  required String fromUser,
  required ClaimedKeys fromPhone,
  int index = 0,
}) {
  final text = jsonEncode({
    'v': 1,
    'gs': sessionId,
    'g': chat,
    'u': maker,
    'sk': signer.signingKey,
    'k': 'key:$sessionId@$index',
  });
  return WaitingGroupKey(
    sessionId: sessionId,
    conversationId: chat,
    senderId: maker,
    signingKey: signer.signingKey,
    signature: sig(
      signer.signingKey,
      groupSessionStatement(maker, chat, sessionId),
    ),
    fromUser: fromUser,
    ciphertext: SymSessionEngine.sealFrom(fromPhone.identityKey, text),
    olmType: 1,
  );
}

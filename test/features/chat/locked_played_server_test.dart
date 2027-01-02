// What a phone does with whatever the server says, for locked chats: the
// app's own GroupLocker, TextLocker and message opener over the real Olm and
// Megolm engines (vodozemac) and the encrypted store. The server's answers
// are played by the test (test/support/real_phone.dart).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/locked_votes.dart';
import 'package:sis/features/chat/domain/locked_vote_repository.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/data/crypto/rust/api/megolm.dart';
import 'package:sis/data/crypto/rust/api/olm.dart';
import 'package:sis/data/crypto/rust_ready.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/group_key_server.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../support/real_phone.dart';

const ana = 'ana', ben = 'ben', eve = 'eve';
const anaMember = Member(userId: ana, displayName: ana);
const hikers = Conversation(id: 'g1', title: 'Hikers', other: anaMember);
const direct = Conversation(id: 'c1', other: anaMember);

/// A phone the test holds itself: its account, as a server could make one for any user id.
class Hand {
  Hand(this.user) : account = OlmAccount();
  final String user;
  final OlmAccount account;

  ClaimedKeys get keys => ClaimedKeys(
    identityKey: account.identityKey(),
    signingKey: account.ed25519Key(),
    deviceSignature: account.sign(
      message: deviceStatement(
        user,
        account.identityKey(),
        account.ed25519Key(),
      ),
    ),
    oneTimeKey: '',
    isFallback: false,
    lockLevel: lockLevelGroups,
  );

  /// [keys] with a new one-time key of this phone, as a claim returns them.
  ClaimedKeys claimed() {
    final k = keys;
    return ClaimedKeys(
      identityKey: k.identityKey,
      signingKey: k.signingKey,
      deviceSignature: k.deviceSignature,
      oneTimeKey: account.generateOneTimeKeys(count: 1).single,
      isFallback: false,
      lockLevel: k.lockLevel,
    );
  }

  OlmSession to(RealPhone p) => account.createOutboundSession(
    theirIdentityKey: p.account.identityKey,
    theirOneTimeKey: p.freeKeys.removeAt(0),
  );

  /// The key of [session] for [p], as [maker]'s, signed by this phone.
  WaitingGroupKey share(
    RealPhone p,
    GroupOutbound session, {
    required String maker,
    String chat = 'g1',
  }) {
    final sid = session.sessionId();
    final text = jsonEncode({
      'v': 1,
      'gs': sid,
      'g': chat,
      'u': maker,
      'sk': account.ed25519Key(),
      'k': session.inbound().exportAt(index: 0)!,
    });
    final sealed = to(p).encrypt(plaintext: utf8.encode(text));
    return WaitingGroupKey(
      sessionId: sid,
      conversationId: chat,
      senderId: maker,
      signingKey: account.ed25519Key(),
      signature: account.sign(message: groupSessionStatement(maker, chat, sid)),
      fromUser: user,
      ciphertext: base64.encode(sealed.body),
      olmType: sealed.messageType,
    );
  }
}

const id1 = '11111111-2222-4333-8444-555555555555';
const id2 = '11111111-2222-4333-8444-666666666666';

Message groupRow(GroupOutbound s, String text, {String sender = ana}) {
  final env = utf8.encode(encodeEnvelope(id: id1, text: text, chat: 'g1'));
  return Message(
    id: id1,
    conversationId: 'g1',
    senderId: sender,
    body: lockedBodyPlaceholder,
    createdAt: DateTime.now(),
    ciphertext: '${s.sessionId()}:${base64.encode(s.encrypt(plaintext: env))}',
    olmType: groupOlmType,
  );
}

Future<String> shown(RealPhone p, Message row) async =>
    (await p.c.read(messageOpenerProvider).open([row])).single.body;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureRustLib);

  group('a group key', () {
    test('handed out by someone else than its maker is not kept', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final e = Hand(eve);
      b.dir.keys[eve] = e.keys;
      final forged = GroupOutbound();
      b.server.waitingKeys.add(e.share(b, forged, maker: ana));
      await b.c.read(groupLockerProvider).exchange();
      expect(await shown(b, groupRow(forged, 'hello')), lockedBodyPlaceholder);
    });

    test('signed by another key than the maker\'s phone is not kept', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final a = Hand(ana);
      final other = Hand(ana);
      b.dir.keys[ana] = a.keys;
      final forged = GroupOutbound();
      // the share comes over ana's Olm session but is signed with another key
      final w = other.share(b, forged, maker: ana);
      final sealed = a
          .to(b)
          .encrypt(
            plaintext: utf8.encode(
              jsonEncode({
                'v': 1,
                'gs': w.sessionId,
                'g': 'g1',
                'u': ana,
                'sk': w.signingKey,
                'k': forged.inbound().exportAt(index: 0)!,
              }),
            ),
          );
      b.server.waitingKeys.add(
        WaitingGroupKey(
          sessionId: w.sessionId,
          conversationId: 'g1',
          senderId: ana,
          signingKey: w.signingKey,
          signature: w.signature,
          fromUser: ana,
          ciphertext: base64.encode(sealed.body),
          olmType: sealed.messageType,
        ),
      );
      await b.c.read(groupLockerProvider).exchange();
      expect(await shown(b, groupRow(forged, 'hello')), lockedBodyPlaceholder);
    });

    test('from the maker opens the maker\'s messages', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      final s = GroupOutbound();
      b.server.waitingKeys.add(a.share(b, s, maker: ana));
      await b.c.read(groupLockerProvider).exchange();
      final row = groupRow(s, 'hello');
      expect(await shown(b, row), 'hello');
      expect(b.server.waitingKeys, isEmpty);
    });

    test('from new keys of a compared maker waits for the member', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final a = Hand(ana);
      final codes = b.c.read(securityCodeStoreProvider)!;
      await codes.markVerified(
        ana,
        VerifiedKeys(
          curve25519: a.keys.identityKey,
          ed25519: a.keys.signingKey,
        ),
      );
      // the server says ana is now on another phone
      final fake = Hand(ana);
      b.dir.keys[ana] = fake.keys;
      final s = GroupOutbound();
      b.server.waitingKeys.add(fake.share(b, s, maker: ana));
      await b.c.read(groupLockerProvider).exchange();
      expect(await shown(b, groupRow(s, 'hello')), lockedBodyPlaceholder);
      expect(b.server.waitingKeys, hasLength(1));
    });
  });

  group('a key asked for', () {
    late String first;
    Future<(RealPhone, GroupSending)> maker() async {
      final a = await RealPhone.make(ana, chats: [hikers]);
      final engine = a.c.read(groupEngineProvider)!;
      final s = switch (await engine.start('g1', ana)) {
        Ok(:final value) => value,
        Err() => throw StateError('start'),
      };
      await engine.handedOut(s.sessionId, const {});
      first = switch (await engine.lock('g1', s.sessionId, 'one')) {
        Ok(:final value) => value.ciphertext,
        Err() => throw StateError('lock'),
      };
      return (a, s);
    }

    GroupKeyRequest ask(GroupSending s, Hand who) => GroupKeyRequest(
      sessionId: s.sessionId,
      conversationId: 'g1',
      senderId: ana,
      userId: who.user,
      keys: who.keys,
      first: first,
    );

    test('goes to nobody outside the roster', () async {
      final (a, s) = await maker();
      final e = Hand(eve);
      a.server.members = const GroupRoster(
        lockable: true,
        locked: true,
        members: [],
      );
      a.dir.claims[eve] = [e.claimed()];
      a.server.asked.add(ask(s, e));
      await a.c.read(groupLockerProvider).exchange();
      expect(a.server.shares, isEmpty);
    });

    test('goes to a member of the roster on the phone listed', () async {
      final (a, s) = await maker();
      final b = Hand(ben);
      a.server.members = GroupRoster(
        lockable: true,
        locked: true,
        members: [(userId: ben, keys: b.keys)],
      );
      a.dir.claims[ben] = [b.claimed()];
      a.server.asked.add(ask(s, b));
      await a.c.read(groupLockerProvider).exchange();
      expect(a.server.shares.single.shares.single.userId, ben);
    });

    test('of another member\'s session is not answered', () async {
      final (a, _) = await maker();
      final b = Hand(ben);
      final other = GroupOutbound();
      final req = GroupKeyRequest(
        sessionId: other.sessionId(),
        conversationId: 'g1',
        senderId: 'cem',
        userId: ben,
        keys: b.keys,
        first: first,
      );
      a.server.members = GroupRoster(
        lockable: true,
        locked: true,
        members: [(userId: ben, keys: b.keys)],
      );
      a.dir.claims[ben] = [b.claimed()];
      a.server.asked.add(req);
      await a.c.read(groupLockerProvider).exchange();
      expect(a.server.shares, isEmpty);
    });
  });

  group('a one-to-one message', () {
    Message olmRow(Hand a, RealPhone b, String chat, {String? names}) {
      final env = encodeEnvelope(id: id1, text: 'just us', chat: names);
      final sealed = a.to(b).encrypt(plaintext: utf8.encode(env));
      return Message(
        id: id1,
        conversationId: chat,
        senderId: ana,
        body: lockedBodyPlaceholder,
        createdAt: DateTime.now(),
        ciphertext: base64.encode(sealed.body),
        olmType: sealed.messageType,
      );
    }

    test('opens in the chat it names', () async {
      final b = await RealPhone.make(ben, chats: [direct]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      expect(await shown(b, olmRow(a, b, 'c1', names: 'c1')), 'just us');
    });

    test('does not open in another chat', () async {
      final b = await RealPhone.make(ben, chats: [direct]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      expect(
        await shown(b, olmRow(a, b, 'c2', names: 'c1')),
        lockedBodyPlaceholder,
      );
    });

    test('does not open in a locked group', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      await b.c
          .read(cipherChatMemoryProvider)!
          .markHeld(groupHeldSlot('g1'), DateTime.now());
      expect(await shown(b, olmRow(a, b, 'g1')), lockedBodyPlaceholder);
    });
  });

  group('a message opened once', () {
    test('does not open again under another chat', () async {
      final b = await RealPhone.make(ben, chats: [direct]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      final env = encodeEnvelope(id: id1, text: 'just us', chat: 'c1');
      final sealed = a.to(b).encrypt(plaintext: utf8.encode(env));
      Message row(String chat) => Message(
        id: id1,
        conversationId: chat,
        senderId: ana,
        body: lockedBodyPlaceholder,
        createdAt: DateTime.now(),
        ciphertext: base64.encode(sealed.body),
        olmType: sealed.messageType,
      );
      expect(await shown(b, row('c1')), 'just us');
      expect(await shown(b, row('c2')), lockedBodyPlaceholder);
      expect(await shown(b, row('g9')), lockedBodyPlaceholder);
    });

    test('of a group does not open under another group', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      final s = GroupOutbound();
      b.server.waitingKeys.add(a.share(b, s, maker: ana));
      await b.c.read(groupLockerProvider).exchange();
      final r = groupRow(s, 'for g1 only');
      expect(await shown(b, r), 'for g1 only');
      final moved = Message(
        id: r.id,
        conversationId: 'g2',
        senderId: ana,
        body: r.body,
        createdAt: r.createdAt,
        ciphertext: r.ciphertext,
        olmType: r.olmType,
      );
      expect(await shown(b, moved), lockedBodyPlaceholder);
    });
  });

  group('a ballot of a group poll', () {
    const poll = '99999999-2222-4333-8444-555555555555';
    String ballotOf(String who) => encodePollBallot(
      PollBallot(messageId: poll, userId: who, seq: 1, choices: {0}),
    );
    LockedVote vote(String who, String ciphertext, int olmType) => LockedVote(
      messageId: poll,
      userId: who,
      conversationId: 'g1',
      ciphertext: ciphertext,
      olmType: olmType,
      updatedAt: DateTime.now(),
    );
    Future<Set<String>> kept(RealPhone b, LockedVote row) async {
      final votes = b.c.read(lockedVotesProvider);
      await votes.open([row]);
      await votes.open([row]);
      return (await b.c.read(ballotStoreProvider)!.ofMessage(poll)).keys
          .toSet();
    }

    Future<RealPhone> phone(List<String> members) async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      await b.c
          .read(cipherChatMemoryProvider)!
          .markHeld(groupHeldSlot('g1'), DateTime.now());
      b.server.members = GroupRoster(
        lockable: true,
        locked: true,
        members: [for (final m in members) (userId: m, keys: null)],
      );
      return b;
    }

    test('is not taken over Olm in a locked group', () async {
      final b = await phone([ana]);
      final x = Hand(ana);
      b.dir.keys[ana] = x.keys;
      final sealed = x.to(b).encrypt(plaintext: utf8.encode(ballotOf(ana)));
      expect(
        await kept(
          b,
          vote(ana, base64.encode(sealed.body), sealed.messageType),
        ),
        isEmpty,
      );
    });

    Future<String> groupBallot(RealPhone b, Hand who) async {
      final s = GroupOutbound();
      b.server.waitingKeys.add(who.share(b, s, maker: who.user));
      await b.c.read(groupLockerProvider).exchange();
      final text = utf8.encode(ballotOf(who.user));
      return '${s.sessionId()}:${base64.encode(s.encrypt(plaintext: text))}';
    }

    test('of someone outside the roster is not counted', () async {
      final b = await phone([ana]);
      final x = Hand('xavier');
      b.dir.keys['xavier'] = x.keys;
      final cipher = await groupBallot(b, x);
      expect(await kept(b, vote('xavier', cipher, groupOlmType)), isEmpty);
    });

    test('of a member is counted', () async {
      final b = await phone([ana]);
      final a = Hand(ana);
      b.dir.keys[ana] = a.keys;
      final cipher = await groupBallot(b, a);
      expect(await kept(b, vote(ana, cipher, groupOlmType)), {ana});
    });
  });

  test(
    'a key the server passed over is handed out again when it says so',
    () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final hands = {
        for (final n in [ana, eve]) n: Hand(n),
      };
      for (final MapEntry(key: n, value: h) in hands.entries) {
        b.dir.keys[n] = h.keys;
        b.dir.claims[n] = [h.claimed()];
      }
      void members(List<String> now) => b.server.members = GroupRoster(
        lockable: true,
        locked: true,
        members: [for (final n in now) (userId: n, keys: hands[n]!.keys)],
      );
      Future<void> send({bool refused = false}) async => expect(
        await b.c
            .read(textLockerProvider)
            .lock(
              conversationId: 'g1',
              messageId: id1,
              text: 'hi',
              after: refused ? const GroupKeysStaleFailure() : null,
            ),
        isA<Ok<QueuedCiphertext?>>(),
      );
      Iterable<List<String>> handed() =>
          b.server.shares.map((s) => [for (final x in s.shares) x.userId]);
      members([ana]);
      await send();
      expect(b.server.starts.single.shares.single.userId, ana);
      await send();
      expect(handed(), isEmpty, reason: 'once is enough');
      // Ana was out for a moment and is back: the server skipped her key.
      await send(refused: true);
      expect(handed(), [
        [ana],
      ]);
      // Somebody new: only they need it.
      members([ana, eve]);
      await send(refused: true);
      expect(handed().last, [eve]);
      expect(b.server.starts, hasLength(1), reason: 'still one session');
    },
  );

  group('a chat this phone knows as locked', () {
    for (final listed in [
      const Conversation(id: 'c1', isSystem: true, other: anaMember),
      const Conversation(id: 'c1', isAdminChat: true, other: anaMember),
      const Conversation(id: 'c1', title: 'Now a group', other: anaMember),
    ]) {
      test('is not sent to readable when listed as '
          '${listed.isSystem
              ? 'system'
              : listed.isAdminChat
              ? 'admin'
              : 'group'}', () async {
        final b = await RealPhone.make(ben, chats: [listed]);
        await b.c
            .read(cipherChatMemoryProvider)!
            .markHeld('c1', DateTime.now());
        final locked = await b.c
            .read(textLockerProvider)
            .lock(conversationId: 'c1', messageId: id1, text: 'hi');
        expect(locked, isA<Err<QueuedCiphertext?>>());
      });
    }

    test('a group is not sent to readable when listed as direct', () async {
      final b = await RealPhone.make(ben, chats: [direct]);
      await b.c
          .read(cipherChatMemoryProvider)!
          .markHeld(groupHeldSlot('c1'), DateTime.now());
      final locked = await b.c
          .read(textLockerProvider)
          .lock(conversationId: 'c1', messageId: id1, text: 'hi');
      expect(locked, isA<Err<QueuedCiphertext?>>());
    });

    test(
      'after this phone itself locked there, before any row came back: '
      'listed as system or admin, a private chat takes nothing readable',
      () async {
        for (final listed in [
          const Conversation(id: 'c1', isSystem: true, other: anaMember),
          const Conversation(id: 'c1', isAdminChat: true, other: anaMember),
          const Conversation(id: 'c1', title: 'Now a group', other: anaMember),
        ]) {
          final b = await RealPhone.make(ben, chats: [direct]);
          final x = Hand(ana);
          final free = x.account.generateOneTimeKeys(count: 1);
          b.dir.keys[ana] = x.keys;
          b.dir.claims[ana] = [
            ClaimedKeys(
              identityKey: x.keys.identityKey,
              signingKey: x.keys.signingKey,
              deviceSignature: x.keys.deviceSignature,
              oneTimeKey: free.single,
              isFallback: false,
              lockLevel: x.keys.lockLevel,
            ),
          ];
          final locker = b.c.read(textLockerProvider);
          Future<Result<QueuedCiphertext?>> send(String id) =>
              locker.lock(conversationId: 'c1', messageId: id, text: 'hi');
          final first = await send(id1);
          expect((first as Ok<QueuedCiphertext?>).value, isNotNull);
          b.chat.conversationsResult = Ok([listed]);
          await b.c.read(conversationListProvider.notifier).reloadQuietly();
          expect(await send(id2), isA<Err<QueuedCiphertext?>>());
        }
      },
    );

    test('after this phone itself locked there, before any row came back: a '
        'group the server calls open takes nothing readable', () async {
      final b = await RealPhone.make(ben, chats: [hikers]);
      final locker = b.c.read(textLockerProvider);
      Future<Result<QueuedCiphertext?>> send(String id) =>
          locker.lock(conversationId: 'g1', messageId: id, text: 'hi');
      final first = await send(id1);
      expect((first as Ok<QueuedCiphertext?>).value, isNotNull);
      b.server.members = const GroupRoster(
        lockable: false,
        locked: false,
        members: [],
      );
      b.c.read(groupLockerProvider).stale('g1');
      expect(await send(id2), isA<Err<QueuedCiphertext?>>());
    });

    test('a send in a group while its first locked message comes in is not '
        'refused', () async {
      for (var turns = 0; turns < 12; turns++) {
        final b = await RealPhone.make(ben, chats: [hikers]);
        final opening = b.c.read(messageOpenerProvider).open([
          groupRow(GroupOutbound(), 'first'),
        ]);
        for (var t = 0; t < turns; t++) {
          await b.c
              .read(cipherChatMemoryProvider)!
              .heldSince(groupHeldSlot('other'));
        }
        final sent = await b.c
            .read(textLockerProvider)
            .lock(conversationId: 'g1', messageId: id2, text: 'hi');
        expect(sent, isA<Ok<QueuedCiphertext?>>(), reason: '$turns turns in');
        await opening;
      }
    });
  });
}

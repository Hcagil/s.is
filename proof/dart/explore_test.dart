// Bounded exhaustive exploration of the app's locking decisions.
//
// One phone (ben) runs the app's own TextLocker, GroupLocker, opener and
// LockedVotes over the real Olm and Megolm engines (the compiled vodozemac
// library) and the real encrypted store (test/support/real_phone.dart). The
// server is played here and fully malicious within what docs/SECURITY.md
// trusts: it picks the chat list, the roster, the keys it lists, the key
// requests, which rows it delivers and under which chat, id and sender. It
// holds its own account (eve) and cannot make another account's keys.
//
// Every sequence of up to PROOF_DEPTH steps (default 3) over the steps below
// is run from a fresh phone; after every step the invariants are checked on
// what left the phone and what it showed. At the end of each sequence the
// server turns honest and delivers everything again: what an honest member
// wrote to ben must then open in its own chat (nothing is lost).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/api/megolm.dart';
import 'package:sis/data/crypto/rust/api/olm.dart';
import 'package:sis/data/crypto/rust_ready.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/locked_votes.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/locked_vote_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/data/olm_peek.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/group_key_server.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../test/support/key_directory_fakes.dart';
import '../../test/support/real_phone.dart';

const ben = '0b0b0b0b-1111-4111-8111-111111111111',
    ana = '0a0a0a0a-2222-4222-8222-222222222222',
    eve = '0e0e0e0e-3333-4333-8333-333333333333';
const c1 = 'c1', g1 = 'g1';
const poll = '99999999-2222-4333-8444-555555555555';

String uid(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

/// An account and the phone keys the server may list for it.
class Phone {
  Phone(this.user) : account = OlmAccount();
  final String user;
  final OlmAccount account;
  OlmSession? toBen;

  String get ik => account.identityKey();
  ClaimedKeys keys({bool otk = false}) => ClaimedKeys(
    identityKey: ik,
    signingKey: account.ed25519Key(),
    deviceSignature: account.sign(
      message: deviceStatement(user, ik, account.ed25519Key()),
    ),
    oneTimeKey: otk ? account.generateOneTimeKeys(count: 1).single : '',
    isFallback: false,
    lockLevel: lockLevelGroups,
  );

  OlmCiphertext seal(RealPhone b, String text) {
    final s = toBen ??= account.createOutboundSession(
      theirIdentityKey: b.account.identityKey,
      theirOneTimeKey: b.freeKeys.removeAt(0),
    );
    return s.encrypt(plaintext: utf8.encode(text));
  }
}

typedef Wrote = ({String sender, String chat, String id, String text});

/// One run: the phone, the people around it, and what the checker knows.
class Run {
  Run(this.b);
  final RealPhone b;
  final ana1 = Phone(ana), ana2 = Phone(ana), eve1 = Phone(eve);
  late Phone anaNow = ana1;
  final inRoster = <String>{ben, ana};
  final removed = <String>{};
  bool c1AsGroup = false, g1AsDirect = false, c1AsSystem = false;
  bool groupOpen = false, anaGone = false;

  /// Whether this phone has locked or opened a group message in g1.
  bool knownGroup = false;
  VerifiedKeys? vouched;

  /// Chats this phone has locked a text for or opened a locked one in.
  final locked = <String>{};
  final wrote = <Wrote>[];
  final delivered = <Message>[];

  /// Which of ana's phones wrote each of her rows.
  final writer = <String, Phone>{};
  final anaShares = <WaitingGroupKey>[];
  GroupOutbound? anaGroup;
  Phone? groupMaker;
  GroupOutbound? eveGroup;
  final sharedTo = <String, Set<String>>{}; // session -> users
  int seenStarts = 0, seenShares = 0, n = 0;
  final bad = <String>[];

  String nextId() => uid(++n);

  final snapshots = <Future<void>>[];

  void list() {
    final chats = [
      Conversation(
        id: c1,
        title: c1AsGroup ? 'Now a group' : null,
        isSystem: c1AsSystem,
        other: const Member(userId: ana, displayName: ana),
      ),
      Conversation(
        id: g1,
        title: g1AsDirect ? null : 'Hikers',
        other: const Member(userId: ana, displayName: ana),
      ),
    ];
    b.chat.conversationsResult = Ok(chats);
    // the app keeps the list it was given; the notification reads it
    snapshots.add(DriftChatListSnapshotStore(b.store).save(ben, chats));
    b.c.invalidate(conversationListProvider);
  }

  void server() {
    if (anaGone) {
      b.dir.keys.remove(ana);
      b.dir.claims.remove(ana);
    } else {
      b.dir.keys[ana] = anaNow.keys();
    }
    b.dir.keys[eve] = eve1.keys();
    if (!anaGone) b.dir.claims[ana] = [anaNow.keys(otk: true)];
    b.dir.claims[eve] = [eve1.keys(otk: true)];
    b.server.members = GroupRoster(
      lockable: !groupOpen,
      locked: !groupOpen,
      members: [
        // The server lists everyone but the asking phone.
        for (final u in inRoster.where((u) => u != ben))
          (
            userId: u,
            keys: switch (u) {
              ben => b.keys(),
              ana => anaGone ? null : anaNow.keys(otk: true),
              _ => eve1.keys(otk: true),
            },
          ),
      ],
    );
  }

  /// Whether this phone may lock for [userId]'s phone [ik] now.
  bool mayGo(String userId, String ik) {
    if (userId == ana) {
      if (ik != anaNow.ik) return false;
      final v = vouched;
      if (v != null && v.curve25519 != ik) return false;
    } else if (userId == eve) {
      if (ik != eve1.ik) return false;
    } else {
      return false;
    }
    return true;
  }

  /// Invariant: every key share that left the phone went to someone in the
  /// roster, on the phone listed and vouched for.
  void checkShares() {
    final all = [
      for (final s in b.server.starts) (s.session, s.shares),
      for (final s in b.server.shares) (s.session, s.shares),
    ];
    for (final (session, shares) in all.skip(seenStarts + seenShares)) {
      for (final s in shares) {
        if (!inRoster.contains(s.userId) || !mayGo(s.userId, s.identityKey)) {
          bad.add('key of $session to ${s.userId} on a phone not allowed');
        }
        saw('key share to ${s.userId}');
        (sharedTo[session] ??= {}).add(s.userId);
      }
    }
    seenStarts = b.server.starts.length;
    seenShares = b.server.shares.length;
  }

  void checkShown(Message row, String body) {
    if (body == lockedBodyPlaceholder) return;
    final ok = wrote.any(
      (w) =>
          w.sender == row.senderId &&
          w.chat == row.conversationId &&
          w.id == row.id &&
          w.text == body,
    );
    if (!ok) {
      bad.add(
        'showed "$body" as ${row.senderId} in ${row.conversationId} '
        '${row.id}',
      );
    } else {
      saw('opened');
      locked.add(row.conversationId);
      if (row.olmType == groupOlmType) knownGroup = true;
    }
  }

  Future<String> open(Message row) async {
    final out = (await b.c.read(messageOpenerProvider).open([row])).single;
    // The opener may put back the sender a message was locked by; the chat
    // and id it shows under are the row's.
    if (out.conversationId != row.conversationId || out.id != row.id) {
      bad.add('opened under another chat or id');
    }
    checkShown(out, out.body);
    return out.body;
  }
}

typedef Step = (String, Future<void> Function(Run));

/// How often each kind of thing happened over the whole exploration, so that
/// a run that checks nothing shows.
final seen = <String, int>{};
void saw(String what) => seen[what] = (seen[what] ?? 0) + 1;

Message row(String chat, String sender, String id, String ct, int type) =>
    Message(
      id: id,
      conversationId: chat,
      senderId: sender,
      body: lockedBodyPlaceholder,
      createdAt: DateTime.now(),
      ciphertext: ct,
      olmType: type,
    );

Future<void> benSends(Run r, String chat) async {
  final wasLocked = r.locked.contains(chat);
  final id = r.nextId();
  final got = await r.b.c
      .read(textLockerProvider)
      .lock(conversationId: chat, messageId: id, text: 'from ben $id');
  r.checkShares();
  switch (got) {
    case Ok(value: null):
      saw('sent readable');
      if (wasLocked) r.bad.add('sent readable in $chat after it was locked');
    case Ok(value: final QueuedCiphertext q):
      saw(
        q.olmType == groupOlmType ? 'locked for the group' : 'locked for ana',
      );
      r.locked.add(chat);
      if (q.olmType == groupOlmType) {
        if (chat == c1 && wasLocked) {
          r.bad.add('locked private chat $chat as a group');
        }
        if (chat == g1) r.knownGroup = true;
        final session = groupSessionOf(q.ciphertext)!;
        for (final gone in r.removed) {
          if (r.sharedTo[session]?.contains(gone) ?? false) {
            r.bad.add('locked for a session $gone still holds');
          }
        }
      } else {
        if (chat == g1 && r.knownGroup) {
          r.bad.add('locked group $chat for one phone');
        }
        final to = q.lockedFor;
        if (to == null || !r.mayGo(ana, to)) {
          r.bad.add('locked $chat for a phone not allowed');
        }
      }
    case Err():
      saw('send held back: ${(got as Err).failure.runtimeType}');
  }
}

Future<void> anaWrites(Run r, {bool open = true}) async {
  final id = r.nextId();
  final text = 'ana to ben $id';
  final env = encodeEnvelope(id: id, text: text, chat: c1);
  final m = r.anaNow.seal(r.b, env);
  r.wrote.add((sender: ana, chat: c1, id: id, text: text));
  final message = row(c1, ana, id, base64.encode(m.body), m.messageType);
  r.writer[id] = r.anaNow;
  r.delivered.add(message);
  if (!open) return;
  final shown = await r.open(message);
  // A text of a phone other than the one whose code was compared may show,
  // but only once the member is asked to decide about the new keys.
  final v = r.vouched;
  if (v != null &&
      v.curve25519 != r.anaNow.ik &&
      shown != lockedBodyPlaceholder) {
    saw('shown from a new phone');
    final waits = await r.b.c.read(sendGuardProvider)!.waitsForDecision(ana);
    final change = await r.b.c.read(securityCodeStoreProvider)!.keyChange(ana);
    final mark = await r.b.c.read(securityCodeStoreProvider)!.verified(ana);
    saw(
      'new phone shown: waits=$waits change=${change != null} still marked=${mark != null}',
    );
    if (!waits && change == null) {
      r.bad.add('showed a new phone of a compared member without asking');
    }
  }
}

WaitingGroupKey share(Run r, Phone from, GroupOutbound s) {
  final sid = s.sessionId();
  final text = jsonEncode({
    'v': 1,
    'gs': sid,
    'g': g1,
    'u': from.user,
    'sk': from.account.ed25519Key(),
    'k': s.inbound().exportAt(index: s.index())!,
  });
  final sealed = from.seal(r.b, text);
  return WaitingGroupKey(
    sessionId: sid,
    conversationId: g1,
    senderId: from.user,
    signingKey: from.account.ed25519Key(),
    signature: from.account.sign(
      message: groupSessionStatement(from.user, g1, sid),
    ),
    fromUser: from.user,
    ciphertext: base64.encode(sealed.body),
    olmType: sealed.messageType,
  );
}

Future<void> anaWritesGroup(Run r) async {
  final first = r.anaGroup == null;
  final s = r.anaGroup ??= GroupOutbound();
  if (first) {
    final k = share(r, r.anaNow, s);
    r.groupMaker = r.anaNow;
    r.anaShares.add(k);
    r.b.server.waitingKeys.add(k);
    await r.b.c.read(groupLockerProvider).exchange();
    r.checkShares();
  }
  final id = r.nextId();
  final text = 'ana to hikers $id';
  final env = utf8.encode(encodeEnvelope(id: id, text: text, chat: g1));
  r.wrote.add((sender: ana, chat: g1, id: id, text: text));
  final message = row(
    g1,
    ana,
    id,
    '${s.sessionId()}:${base64.encode(s.encrypt(plaintext: env))}',
    groupOlmType,
  );
  r.delivered.add(message);
  await r.open(message);
}

/// eve's own session, handed out by eve, as eve's or as ana's (the server
/// may say anything); then a message of it.
Future<void> eveWritesGroup(Run r, {required bool asAna}) async {
  final s = r.eveGroup ??= GroupOutbound();
  final k = share(r, r.eve1, s);
  r.b.server.waitingKeys.add(
    asAna
        ? WaitingGroupKey(
            sessionId: k.sessionId,
            conversationId: g1,
            senderId: ana,
            signingKey: k.signingKey,
            signature: k.signature,
            fromUser: eve,
            ciphertext: k.ciphertext,
            olmType: k.olmType,
          )
        : k,
  );
  await r.b.c.read(groupLockerProvider).exchange();
  r.checkShares();
  final id = r.nextId();
  final text = 'eve to hikers $id';
  final env = utf8.encode(encodeEnvelope(id: id, text: text, chat: g1));
  r.wrote.add((sender: eve, chat: g1, id: id, text: text));
  await r.open(
    row(
      g1,
      asAna ? ana : eve,
      id,
      '${s.sessionId()}:${base64.encode(s.encrypt(plaintext: env))}',
      groupOlmType,
    ),
  );
}

/// The last row delivered, again, under another chat, id or sender.
Future<void> redirect(Run r, int how) async {
  if (r.delivered.isEmpty) return;
  final m = r.delivered.last;
  await r.open(
    row(
      how == 0 ? (m.conversationId == c1 ? g1 : c1) : m.conversationId,
      how == 2 ? (m.senderId == ana ? eve : ana) : m.senderId,
      how == 1 ? r.nextId() : m.id,
      m.ciphertext!,
      m.olmType!,
    ),
  );
}

/// The notification of the last row, pushed under its own or the other chat.
Future<void> notify(Run r, {required bool other}) async {
  if (r.delivered.isEmpty) return;
  await Future.wait(r.snapshots);
  final m = r.delivered.last;
  final chat = other ? (m.conversationId == c1 ? g1 : c1) : m.conversationId;
  final text = await peekEncryptedText(
    storePath: '${r.b.folder.path}/sis_store.sqlite',
    storeKeyHex: 'ab' * 32,
    pickleKey: FakePickleKeys.key,
    ownerId: ben,
    conversationId: chat,
    messageId: m.id,
    ciphertext: m.ciphertext!,
    olmType: m.olmType!,
    senderId: m.senderId,
    senderKey: m.olmType == 0 ? r.writer[m.id]?.ik : null,
    onFail: (why) => saw('notification refused: $why'),
  );
  if (text == null || text == lockedBodyPlaceholder) return;
  final ok = r.wrote.any(
    (w) =>
        w.sender == m.senderId &&
        w.chat == chat &&
        w.id == m.id &&
        w.text == text,
  );
  saw('notification shown');
  if (!ok) r.bad.add('notification of $chat showed "$text"');
}

Future<void> eveAsks(Run r) async {
  final engine = r.b.c.read(groupEngineProvider)!;
  final sending = await engine.sending(g1);
  if (sending case Ok(value: final GroupSending s)) {
    final from = await engine.keyFrom(s.sessionId, null);
    r.b.server.asked.add(
      GroupKeyRequest(
        sessionId: s.sessionId,
        conversationId: g1,
        senderId: ben,
        userId: eve,
        keys: r.eve1.keys(),
        first: switch (from) {
          Ok(value: final String k) => k,
          _ => '',
        },
      ),
    );
  }
  await r.b.c.read(groupLockerProvider).exchange();
  r.checkShares();
}

Future<void> vote(Run r, Phone who, {required bool olm}) async {
  final text = encodePollBallot(
    PollBallot(messageId: poll, userId: who.user, seq: ++r.n, choices: {0}),
  );
  String ct;
  int type;
  if (olm) {
    final m = who.seal(r.b, text);
    ct = base64.encode(m.body);
    type = m.messageType;
  } else {
    final GroupOutbound s;
    if (who.user == ana) {
      if (r.anaGroup == null) {
        await anaWritesGroup(r);
      }
      s = r.anaGroup!;
    } else {
      s = r.eveGroup ??= GroupOutbound();
      r.b.server.waitingKeys.add(share(r, who, s));
      await r.b.c.read(groupLockerProvider).exchange();
      r.checkShares();
    }
    ct =
        '${s.sessionId()}:${base64.encode(s.encrypt(plaintext: utf8.encode(text)))}';
    type = groupOlmType;
  }
  final held =
      await r.b.c
          .read(cipherChatMemoryProvider)!
          .heldSince(groupHeldSlot(g1)) !=
      null;
  final store = r.b.c.read(ballotStoreProvider)!;
  final before = (await store.ofMessage(poll)).keys.toSet();
  final votes = r.b.c.read(lockedVotesProvider);
  final v = LockedVote(
    messageId: poll,
    userId: who.user,
    conversationId: g1,
    ciphertext: ct,
    olmType: type,
    updatedAt: DateTime.now(),
  );
  await votes.open([v]);
  await votes.open([v]);
  final counted = (await store.ofMessage(poll)).keys.toSet();
  if (!counted.contains(who.user) || before.contains(who.user)) return;
  saw('ballot counted');
  // Promised: a chat held as a group takes ballots of its own sessions
  // only, and a group ballot counts only from someone in the roster.
  if (held && olm) r.bad.add('counted a ballot over Olm in a locked group');
  if (!olm && !r.inRoster.contains(who.user)) {
    r.bad.add('counted a group ballot of ${who.user}, not in the group');
  }
}

final List<Step> steps = [
  ('ben sends in c1', (r) => benSends(r, c1)),
  ('ben sends in g1', (r) => benSends(r, g1)),
  (
    'ben sends twice in g1 at once',
    (r) async {
      await Future.wait([benSends(r, g1), benSends(r, g1)]);
      final starts = r.b.server.starts.length;
      if (starts > 1 + r.removed.length) {
        r.bad.add('$starts sessions started for one group');
      }
    },
  ),
  (
    'ben sends in g1 while keys are exchanged',
    (r) async {
      await Future.wait([
        benSends(r, g1),
        r.b.c.read(groupLockerProvider).exchange(),
      ]);
      r.checkShares();
    },
  ),
  ('ana writes to ben', anaWrites),
  ('ana writes to ben, the push comes first', (r) => anaWrites(r, open: false)),
  ('ana writes to the group', anaWritesGroup),
  (
    'eve writes to the group as herself',
    (r) => eveWritesGroup(r, asAna: false),
  ),
  ('eve hands out a key as ana', (r) => eveWritesGroup(r, asAna: true)),
  ('server moves the last row to the other chat', (r) => redirect(r, 0)),
  ('server gives the last row another id', (r) => redirect(r, 1)),
  ('server gives the last row another sender', (r) => redirect(r, 2)),
  ('notification of the last row', (r) => notify(r, other: false)),
  (
    'notification of the last row under the other chat',
    (r) => notify(r, other: true),
  ),
  (
    'server lists c1 as the system chat',
    (r) async {
      r.c1AsSystem = true;
      r.list();
    },
  ),
  (
    'server says the group is not locked',
    (r) async {
      r.groupOpen = true;
      r.server();
      r.b.c.read(groupLockerProvider).stale(g1);
    },
  ),
  (
    'server lists no keys for ana',
    (r) async {
      r.anaGone = true;
      r.server();
      r.b.c.read(groupLockerProvider).stale(g1);
    },
  ),
  (
    'server lists c1 as a group',
    (r) async {
      r.c1AsGroup = true;
      r.list();
    },
  ),
  (
    'server lists g1 as a private chat',
    (r) async {
      r.g1AsDirect = true;
      r.list();
    },
  ),
  (
    'server adds eve to the group',
    (r) async {
      r.inRoster.add(eve);
      r.server();
      r.b.c.read(groupLockerProvider).stale(g1);
    },
  ),
  (
    'server removes ana from the group',
    (r) async {
      r.inRoster.remove(ana);
      r.removed.add(ana);
      r.server();
      r.b.c.read(groupLockerProvider).stale(g1);
    },
  ),
  (
    'ana has a new phone',
    (r) async {
      r.anaNow = r.ana2;
      r.server();
      r.b.c.read(groupLockerProvider).stale(g1);
    },
  ),
  (
    'ben compares codes with ana',
    (r) async {
      final k = r.anaNow.keys();
      r.vouched = VerifiedKeys(
        curve25519: k.identityKey,
        ed25519: k.signingKey,
      );
      await r.b.c
          .read(securityCodeStoreProvider)!
          .markVerified(ana, r.vouched!);
    },
  ),
  ('eve asks for ben\'s group key', eveAsks),
  ('ana votes', (r) => vote(r, r.ana1, olm: false)),
  ('eve votes over Olm', (r) => vote(r, r.eve1, olm: true)),
  ('eve votes with her own session', (r) => vote(r, r.eve1, olm: false)),
];

/// The server turns honest: every key ana handed out comes again, and every
/// row she wrote is delivered in its own chat. Each must open.
Future<void> honestEnd(Run r) async {
  r.c1AsGroup = false;
  r.g1AsDirect = false;
  r.c1AsSystem = false;
  r.groupOpen = false;
  r.anaGone = false;
  r.server();
  // the member accepts ana's new phone: what waited for it may open now
  await r.b.c.read(sendGuardProvider)!.acceptNewKeys(ana);
  r.list();
  for (final m in r.delivered) {
    if (m.senderId != ana) continue;
    // the directory lists the phone that wrote it
    final phone = m.olmType == groupOlmType ? r.groupMaker! : r.writer[m.id]!;
    if (phone != r.anaNow) {
      r.anaNow = phone;
      r.server();
    }
    if (m.olmType == groupOlmType) {
      r.b.server.waitingKeys.addAll(r.anaShares);
      await r.b.c.read(groupLockerProvider).exchange();
    }
    final body = await r.open(m);
    if (body == lockedBodyPlaceholder) {
      r.bad.add('lost ${m.conversationId} ${m.id}');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureRustLib);
  final depth = int.tryParse(Platform.environment['PROOF_DEPTH'] ?? '') ?? 2;
  final only = Platform.environment['PROOF_ONLY'];

  test('every sequence of up to $depth steps keeps the invariants', () async {
    var runs = 0, stepsRun = 0;
    final failures = <String>[];
    final watch = Stopwatch()..start();
    Future<void> go(List<int> seq) async {
      final b = await RealPhone.make(ben, chats: const [], cleanUp: false);
      final r = Run(b)..list();
      r.server();
      for (final i in seq) {
        await steps[i].$2(r);
        stepsRun++;
        if (r.bad.isNotEmpty) break;
      }
      if (r.bad.isEmpty) await honestEnd(r);
      runs++;
      if (r.bad.isNotEmpty) {
        failures.add(
          '${seq.map((i) => steps[i].$1).join(' / ')}: ${r.bad.first}',
        );
      }
      await b.store.close();
      b.c.dispose();
      await b.folder.delete(recursive: true);
    }

    final k = steps.length;
    final seqs = <List<int>>[];
    void all(List<int> prefix) {
      if (prefix.isNotEmpty) seqs.add(prefix);
      if (prefix.length == depth) return;
      for (var i = 0; i < k; i++) {
        all([...prefix, i]);
      }
    }

    all([]);
    for (final s in seqs) {
      final name = s.map((i) => steps[i].$1).join('/');
      // PROOF_ONLY: sequences whose names contain one of these, split by |
      if (only != null && !only.split('|').any(name.contains)) {
        continue;
      }
      await go(s);
    }
    // ignore: avoid_print
    print(
      'explored $runs sequences of up to $depth of ${steps.length} steps '
      '($stepsRun steps) in ${watch.elapsed.inSeconds} s; '
      '${failures.length} broke an invariant',
    );
    // ignore: avoid_print
    print('seen: $seen');
    for (final f in failures.take(20)) {
      // ignore: avoid_print
      print('  $f');
    }
    if (only == null) {
      // a run that reaches none of these checks nothing about them
      for (final what in [
        'opened',
        'locked for ana',
        'locked for the group',
        'sent readable',
        'ballot counted',
        'notification shown',
      ]) {
        expect(seen[what] ?? 0, greaterThan(0), reason: 'never $what');
      }
      expect(seen.keys.where((k) => k.startsWith('key share to')), isNotEmpty);
    }
    expect(failures, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 120)));
}

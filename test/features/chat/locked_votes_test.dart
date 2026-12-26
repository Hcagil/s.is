// LockedVotes on two phones with REAL Olm engines and REAL encrypted stores,
// against a stand-in server that keeps one row per member and message like
// locked_poll_votes. What it must hold:
//  * a peer's ballot waits for a message catch-up that began after it was
//    read, is opened once, and is there after a restart without the server;
//  * the member's own is kept before it is sent, so a lost answer or a dead
//    app leaves both phones with the same vote;
//  * an older row served late, a row of another message or voter: ignored;
//  * closing counts what the server already had, and is final on both sides;
//  * without a lock nothing is sent.
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/catch_up_mark.dart';
import 'package:sis/features/chat/application/locked_votes.dart';
import 'package:sis/features/chat/application/open_queue.dart';
import 'package:sis/features/chat/data/store/drift_ballot_store.dart';
import 'package:sis/features/chat/domain/locked_vote_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/session_engine.dart';

import 'reaction_opener_olm_test.dart' show Phone, alice, bob, carol, mid, ok;

const chat = 'c1';
const off = Err<void>(NetworkFailure('off', retryable: true));

/// The server: one row per (message, member); it never learns more.
class Server {
  final rows = <(String, String), LockedVote>{};
  int _clock = 0;

  LockedVote store(String message, String user, String ciphertext, int type) =>
      rows[(message, user)] = LockedVote(
        messageId: message,
        userId: user,
        conversationId: chat,
        ciphertext: ciphertext,
        olmType: type,
        updatedAt: DateTime.utc(2026).add(Duration(minutes: ++_clock)),
      );
}

class Door implements LockedVoteRepository {
  Door(this.server, this.me);
  final Server server;
  final String me;
  bool offline = false;
  int reads = 0;
  final sent = <String>[];

  /// Answers of the next casts; `true` = stored although the answer is lost.
  final answers = <(Result<void>, bool)>[];

  List<LockedVote> get _all =>
      server.rows.values.toList()
        ..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));

  @override
  Future<Result<List<LockedVote>>> votes(String conversationId) async {
    reads++;
    if (offline) return const Err(NetworkFailure('off', retryable: true));
    return Ok(_all);
  }

  @override
  Future<Result<List<LockedVote>>> changedSince(
    DateTime? from, {
    required int limit,
  }) async {
    reads++;
    if (offline) return const Err(NetworkFailure('off', retryable: true));
    return Ok(
      [
        for (final r in _all)
          if (from == null || !r.updatedAt.isBefore(from)) r,
      ].take(limit).toList(),
    );
  }

  @override
  Future<Result<void>> cast(String messageId, String ct, int olmType) async {
    sent.add(ct);
    final (answer, stored) = answers.isEmpty
        ? (const Ok<void>(null), true)
        : answers.removeAt(0);
    if (stored) server.store(messageId, me, ct, olmType);
    return answer;
  }

  @override
  Future<Result<Stream<LockedVote>>> updates(String conversationId) async =>
      const Ok(Stream.empty());
}

/// A group's sessions as far as a ballot sees them: the voter's session opens
/// what they locked once its key is [here].
class Sessions implements GroupEngine {
  final here = <String>{};
  int opened = 0;

  @override
  Future<Result<String>> open({
    required String conversationId,
    required String senderId,
    required String ciphertext,
    PlaintextSave? save,
  }) async {
    final session = groupSessionOf(ciphertext)!;
    if (!here.contains(session)) return const Err(SessionPendingFailure());
    if (session != 'of $senderId') {
      return const Err(UnreadableMessageFailure());
    }
    opened++;
    final text = ciphertext.substring(session.length + 1);
    await save?.writer?.call(text);
    return Ok(text);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One app run on [phone]; [restarted] is the next one over the same store.
class App {
  App(this.phone, this.peer, this.server)
    : door = Door(server, phone.userId),
      store = DriftBallotStore(phone.store) {
    votes = LockedVotes(
      me: () => phone.userId,
      engine: () => phone.engine,
      store: () => store,
      repository: () => door,
      groups: () => groups,
      onMissing: missing.add,
      isGroup: (_) async => groups != null,
      isMember: (_, who) async => !strangers.contains(who),
      lock: lock,
      peerKey: (_) async => peerKey ?? Ok(peer.identity),
      queue: OpenQueue(),
      mark: mark,
      onHeld: () {
        held++;
        if (online) unawaited(Future(catchUp));
      },
    );
    addTearDown(votes.dispose);
  }

  final Phone phone, peer;
  final Server server;
  final Door door;
  final DriftBallotStore store;
  final mark = CatchUpMark();
  late final LockedVotes votes;
  int held = 0;
  GroupEngine? groups;

  /// Voters who are not in the group.
  final strangers = <String>{};
  final missing = <String>[];

  /// The refusals a ballot was locked again after.
  final after = <GroupKeysStaleFailure>[];

  /// Catches up by itself when a ballot waits, as the running app does.
  bool online = false;
  Result<Never>? peerKey;
  Result<QueuedCiphertext?>? lockAnswer;

  App restarted() => App(phone, peer, server);

  Future<Result<QueuedCiphertext?>> lock(
    String _,
    PollBallot b, [
    GroupKeysStaleFailure? stale,
  ]) async {
    if (stale != null) after.add(stale);
    if (groups != null) {
      return Ok(
        QueuedCiphertext('of ${phone.userId}:${encodePollBallot(b)}', 2),
      );
    }
    if (lockAnswer case final answer?) return answer;
    Future<Result<dynamic>> encrypt() => phone.engine.encrypt(
      peer.userId,
      encodePollBallot(b),
      peerIdentityKey: peer.identity.identityKey,
    );
    var r = await encrypt();
    if (r is Err) {
      ok(await phone.engine.createOutbound(peer.userId, peer.claim()));
      r = await encrypt();
    }
    final l = ok(r);
    return Ok(QueuedCiphertext(l.ciphertext as String, l.olmType as int));
  }

  /// A complete message catch-up, as StoreSyncController runs it.
  Future<void> catchUp() async {
    mark.passDone(mark.stamp());
    await votes.sweep();
  }

  /// Everything the server has reaches this phone.
  Future<void> sync() async {
    await catchUp();
    await catchUp();
  }

  Future<Poll> poll(Message m) async => LockedPolls(
    me: phone.userId,
    peer: peer.userId,
    ballots: {m.id: await store.ofMessage(m.id)},
  ).of(m)!;
}

List<int> counts(Poll p) => [for (final o in p.options) o.votes];

Message pollBy(String sender, {int n = 1, bool multiple = false}) => Message(
  id: mid(n),
  conversationId: chat,
  senderId: sender,
  body: 'Lunch?',
  createdAt: DateTime(2026),
  poll: true,
  lockedPoll: PollDraft(
    question: 'Lunch?',
    options: const ['Pizza', 'Soup', 'Fish'],
    multiple: multiple,
    anonymous: false,
  ),
);

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Server server;
  late App a, b;

  setUp(() async {
    server = Server();
    final phoneA = await Phone.make(alice);
    final phoneB = await Phone.make(bob);
    a = App(phoneA, phoneB, server);
    b = App(phoneB, phoneA, server);
  });

  test('vote, change, retract: the other phone follows, and a restart without '
      'the server shows the same', () async {
    final m = pollBy(alice, multiple: true);
    for (final choice in [
      {0},
      {1, 2},
      <int>{},
      {2},
    ]) {
      ok(await b.votes.cast(m, choice));
      await a.sync();
      expect((await b.poll(m)).mine, {for (final i in choice) '${m.id}:$i'});
      expect(counts(await a.poll(m)), [
        for (var i = 0; i < 3; i++) choice.contains(i) ? 1 : 0,
      ]);
    }
    expect(a.phone.engine.decrypts, hasLength(4));

    for (final app in [a.restarted(), b.restarted()]) {
      app.door.offline = true;
      await app.sync();
      expect(counts(await app.poll(m)), [0, 0, 1]);
    }
    expect((await b.restarted().poll(m)).mine, {'${m.id}:2'});
    await a.restarted().sync();
    expect(a.phone.engine.decrypts, hasLength(4), reason: 'never twice');
  });

  test('every ciphertext has the same length', () async {
    final m = pollBy(bob, multiple: true);
    // Past the pre-key messages: both have written once.
    ok(await a.votes.cast(m, {0}));
    await b.sync();
    ok(await b.votes.cast(m, {0}));
    await a.sync();
    ok(await b.votes.cast(m, {0, 1, 2}));
    ok(await b.votes.cast(m, {}));
    ok(await b.votes.close(m, alice));
    expect({
      for (final ct in b.door.sent) base64.normalize(ct).length,
    }, hasLength(1));
  });

  test('a ballot waits for a catch-up that began after it was read', () async {
    final m = pollBy(alice);
    ok(await b.votes.cast(m, {1}));
    await a.catchUp(); // reads it, too late for this pass
    expect(a.held, 1);
    expect(a.phone.engine.decrypts, isEmpty);
    expect((await a.poll(m)).voters, 0);
    await a.catchUp();
    expect((await a.poll(m)).voters, 1);
    expect(a.held, 1);
  });

  test('no keys to be had: tried again later, never lost', () async {
    final m = pollBy(alice);
    ok(await b.votes.cast(m, {1}));
    a.peerKey = const Err(NetworkFailure('off', retryable: true));
    for (var i = 0; i < 5; i++) {
      await a.catchUp();
    }
    expect(a.held, 1, reason: 'no endless catch-ups');
    expect((await a.poll(m)).voters, 0);
    a.peerKey = null;
    await a.catchUp();
    expect((await a.poll(m)).voters, 1);
  });

  test('many ballots in other chats: each taken in once', () async {
    for (var n = 1; n <= 5; n++) {
      ok(await b.votes.cast(pollBy(alice, n: n), {0}));
    }
    await a.sync();
    for (var n = 1; n <= 5; n++) {
      expect((await a.poll(pollBy(alice, n: n))).voters, 1);
    }
    expect(await a.store.takenUntil(), server.rows.values.last.updatedAt);
    expect(a.phone.engine.decrypts, hasLength(5));
  });

  test('an older ballot served after a newer one changes nothing', () async {
    final m = pollBy(alice);
    ok(await b.votes.cast(m, {0}));
    final old = server.rows[(m.id, bob)]!;
    ok(await b.votes.cast(m, {1}));
    await a.sync();
    server.rows[(m.id, bob)] = old;
    ok(await a.votes.refresh(chat));
    await a.sync();
    expect(counts(await a.poll(m)), [0, 1, 0]);
  });

  test('a row moved to another poll does not count there', () async {
    final m = pollBy(alice), other = pollBy(alice, n: 2);
    ok(await b.votes.cast(m, {0}));
    final row = server.rows.remove((m.id, bob))!;
    server.store(other.id, bob, row.ciphertext, row.olmType);
    await a.sync();
    expect((await a.poll(other)).voters, 0);
    expect((await a.poll(m)).voters, 0);
  });

  test('what is no ballot is dropped after one try', () async {
    final m = pollBy(alice);
    ok(await b.votes.cast(m, {1}));
    await a.sync();
    // Broken bytes, then something else bob did lock.
    server.store(m.id, bob, base64Encode(List.filled(300, 9)), 1);
    await a.sync();
    final other = ok(
      await b.phone.engine.encrypt(
        alice,
        'not a ballot',
        peerIdentityKey: a.phone.identity.identityKey,
      ),
    );
    server.store(m.id, bob, other.ciphertext, other.olmType);
    await a.sync();
    final tries = a.phone.engine.decrypts.length, held = a.held;
    for (var i = 0; i < 4; i++) {
      await a.catchUp();
      ok(await a.votes.refresh(chat));
    }
    expect(a.phone.engine.decrypts, hasLength(tries));
    expect(a.held, held);
    expect(counts(await a.poll(m)), [0, 1, 0]);
  });

  group('the way to the server', () {
    test('the answer is lost twice: the vote counts as soon as the server is '
        'read', () async {
      final m = pollBy(alice);
      b.door.answers.addAll([(off, true), (off, true)]);
      expect(await b.votes.cast(m, {1}), isA<Err<void>>());
      expect(b.door.sent.toSet(), hasLength(1), reason: 'the same bytes');
      expect((await b.poll(m)).mine, isEmpty);
      final next = b.restarted();
      await next.sync();
      expect((await next.poll(m)).mine, {'${m.id}:1'});
      await a.sync();
      expect(counts(await a.poll(m)), [0, 1, 0]);
    });

    test('it never arrived: the vote before it still counts', () async {
      final m = pollBy(alice);
      ok(await b.votes.cast(m, {0}));
      b.door.answers.addAll([(off, false), (off, false)]);
      expect(await b.votes.cast(m, {1}), isA<Err<void>>());
      await b.sync();
      await a.sync();
      expect((await b.poll(m)).mine, {'${m.id}:0'});
      expect(counts(await a.poll(m)), [1, 0, 0]);
    });

    test('refused: taken back', () async {
      final m = pollBy(alice);
      b.door.answers.add((const Err(DeniedFailure()), false));
      expect(await b.votes.cast(m, {1}), isA<Err<void>>());
      expect(b.door.sent, hasLength(1));
      expect(await b.store.lastSeq(m.id, bob), 0);
    });

    test('no lock, no vote', () async {
      final m = pollBy(alice);
      for (final answer in <Result<QueuedCiphertext?>>[
        const Ok(null),
        const Err(PeerAppOldFailure()),
        const Err(PeerKeysMissingFailure()),
      ]) {
        b.lockAnswer = answer;
        expect(await b.votes.cast(m, {1}), isA<Err<void>>());
      }
      expect(b.door.sent, isEmpty);
      expect(server.rows, isEmpty);
    });
  });

  group('in a group', () {
    late Sessions atA, atB;
    setUp(() {
      a.groups = atA = Sessions();
      b.groups = atB = Sessions();
    });

    Future<Poll> inGroup(App app, Message m) async => LockedPolls(
      me: app.phone.userId,
      group: true,
      ballots: {m.id: await app.store.ofMessage(m.id)},
    ).of(m)!;

    test('opens at once, no catch-up needed', () async {
      atA.here.add('of $bob');
      final m = pollBy(alice);
      ok(await b.votes.cast(m, {1}));
      ok(await a.votes.refresh(chat));
      expect(counts(await inGroup(a, m)), [0, 1, 0]);
      ok(await a.votes.refresh(chat));
      expect(atA.opened, 1);
    });

    test('waits for its key, and does not hold back the ones after', () async {
      final m = pollBy(alice), next = pollBy(alice, n: 2);
      ok(await b.votes.cast(m, {1}));
      server.store(
        next.id,
        carol,
        'of $carol:${encodePollBallot(PollBallot(messageId: next.id, userId: carol, seq: 1, choices: const {0}))}',
        2,
      );
      atA.here.add('of $carol');
      await a.sync();
      expect(a.missing.toSet(), {'of $bob'});
      expect(counts(await inGroup(a, m)), [0, 0, 0]);
      expect(counts(await inGroup(a, next)), [1, 0, 0]);
      atA.here.add('of $bob');
      await a.votes.openGroups();
      expect(counts(await inGroup(a, m)), [0, 1, 0]);
    });

    test('a stranger\'s vote is none, and no one-to-one lock opens', () async {
      final m = pollBy(alice);
      atA.here.addAll({'of $carol', 'of $bob'});
      a.strangers.add(carol);
      server.store(
        m.id,
        carol,
        'of $carol:${encodePollBallot(PollBallot(messageId: m.id, userId: carol, seq: 1, choices: const {0}))}',
        2,
      );
      b.groups = null;
      ok(await b.votes.cast(m, {1}));
      expect(server.rows[(m.id, bob)]!.olmType, isNot(2));
      await a.sync();
      expect((await inGroup(a, m)).voters, 0);
    });

    test('a row under another name is no vote', () async {
      atA.here.add('of $bob');
      final m = pollBy(alice);
      ok(await b.votes.cast(m, {1}));
      final row = server.rows.remove((m.id, bob))!;
      server.store(m.id, carol, row.ciphertext, 2);
      await a.sync();
      expect((await inGroup(a, m)).voters, 0);
    });

    test('keys out of date: locked again, and only that one counts', () async {
      final m = pollBy(alice);
      b.door.answers.addAll([
        (const Err(GroupKeysStaleFailure(renew: true)), false),
        (const Ok(null), true),
      ]);
      ok(await b.votes.cast(m, {1}));
      expect(b.after.single.renew, isTrue);
      expect(b.door.sent, hasLength(2));
      expect((await inGroup(b, m)).mine, {'${m.id}:1'});
      b.door.answers.addAll([
        for (var i = 0; i < 4; i++) (const Err(GroupKeysStaleFailure()), false),
      ]);
      expect(await b.votes.cast(m, {2}), isA<Err<void>>());
      expect((await inGroup(b, m)).mine, {'${m.id}:1'});
    });

    test('closed with the result as its sender counted it', () async {
      atA.here.add('of $bob');
      atB.here.add('of $alice');
      final m = pollBy(alice);
      ok(await a.votes.cast(m, {0}));
      ok(await b.votes.cast(m, {1}));
      ok(await a.votes.close(m, null));
      ok(await b.votes.cast(m, {2})); // bob has not heard
      for (final app in [a, b]) {
        await app.sync();
        final p = await inGroup(app, m);
        expect(p.closed, isTrue);
        expect(counts(p), [1, 1, 0]);
      }
      final again = await inGroup(a.restarted(), m);
      expect(counts(again), [1, 1, 0]);
    });
  });

  group('closing', () {
    test('counts a vote the server already had, on both phones', () async {
      final m = pollBy(alice);
      a.online = true;
      ok(await a.votes.cast(m, {0}));
      await b.sync();
      ok(await b.votes.cast(m, {1}));
      // alice's phone has not heard of it yet.
      expect((await a.poll(m)).voters, 1);
      ok(await a.votes.close(m, bob));
      await b.sync();
      for (final app in [a, b, a.restarted(), b.restarted()]) {
        final p = await app.poll(m);
        expect(p.closed, isTrue);
        expect(counts(p), [1, 1, 0]);
      }
      expect(
        ((await b.votes.cast(m, {2})) as Err<void>).failure,
        isA<PollClosedFailure>(),
      );
      expect((await a.votes.close(m, bob)), isA<Ok<void>>());
      expect(a.door.sent, hasLength(2), reason: 'closed once');
    });

    test('a vote cast before the closing was heard: one result', () async {
      final m = pollBy(alice);
      a.online = true;
      ok(await b.votes.cast(m, {0}));
      ok(await a.votes.close(m, bob));
      ok(await b.votes.cast(m, {2})); // bob has not heard
      await a.sync();
      await b.sync();
      expect(counts(await a.poll(m)), [1, 0, 0]);
      expect(counts(await b.poll(m)), [1, 0, 0]);
    });

    test('one from the other member is not believed', () async {
      final m = pollBy(alice);
      final row = ok(
        await b.lock(
          chat,
          PollBallot(
            messageId: m.id,
            userId: bob,
            seq: 5,
            choices: const {1},
            closed: true,
            counted: const {0},
          ),
        ),
      )!;
      server.store(m.id, bob, row.ciphertext, row.olmType);
      await a.sync();
      final p = await a.poll(m);
      expect(p.closed, isFalse);
      expect(counts(p), [0, 1, 0]);
      ok(await a.votes.cast(m, {2}));
    });

    test('only the sender may, and not without reading first', () async {
      final m = pollBy(alice);
      expect(await b.votes.close(m, alice), isA<Err<void>>());
      a.door.offline = true;
      expect(await a.votes.close(m, bob), isA<Err<void>>());
      expect(server.rows, isEmpty);
      expect((await a.poll(m)).closed, isFalse);
    });
  });
}

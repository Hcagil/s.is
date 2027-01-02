// DriftBallotStore over a real encrypted store file: newest ballot counts, a
// closing stays, own ballots wait for the server, ballots go with their
// message, all of it survives a restart.
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_ballot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';

import 'store_harness.dart';

late StoreHarness h;
late String key;

DriftMessageStore open() {
  final s = h.open(owner: 'me', key: key);
  addTearDown(s.close);
  return s;
}

PollBallot ballot(int seq, Set<int> choices, {bool closed = false}) =>
    PollBallot(
      messageId: 'm1',
      userId: 'bob',
      seq: seq,
      choices: choices,
      closed: closed,
      counted: closed ? const {1} : const {},
    );

void main() {
  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
  });

  Future<Set<int>?> chosen(DriftBallotStore s) async =>
      (await s.ofChat('c1'))['m1']?['bob']?.choices;

  Future<void> put(DriftBallotStore s, PollBallot b, {bool tried = false}) =>
      s.put(b, conversationId: 'c1', sealed: 'h${b.seq}', tried: tried);

  test('the newest counts, an older one served late does not', () async {
    final s = DriftBallotStore(open());
    await put(s, ballot(5, {0}));
    await put(s, ballot(4, {1}));
    expect(await chosen(s), {0});
    await put(s, ballot(6, {2}));
    expect(await chosen(s), {2});
    expect(await s.has('m1', 'bob', 'h6'), isTrue);
    expect(await s.has('m1', 'bob', 'h5'), isFalse);
  });

  test('nothing replaces a closing, and it survives a restart', () async {
    final first = open();
    await put(DriftBallotStore(first), ballot(5, {0}, closed: true));
    await first.close();
    final s = DriftBallotStore(open());
    await put(s, ballot(9, {2}));
    final kept = (await s.ofMessage('m1'))['bob']!;
    expect(kept.closed, isTrue);
    expect(kept.choices, {0});
    expect(kept.counted, {1});
  });

  test('a tried one counts once the server has it', () async {
    final s = DriftBallotStore(open());
    await put(s, ballot(1, {0}));
    await put(s, ballot(2, {1}), tried: true);
    expect(await chosen(s), {0});
    expect(await s.lastSeq('m1', 'bob'), 2);
    expect(await s.accept('m1', 'bob', 'unknown'), isFalse);
    expect(await s.accept('m1', 'bob', 'h2'), isTrue);
    expect(await s.accept('m1', 'bob', 'h2'), isFalse);
    expect(await chosen(s), {1});
  });

  test('a refused one is forgotten, one that counts is not', () async {
    final s = DriftBallotStore(open());
    await put(s, ballot(1, {0}));
    await put(s, ballot(2, {1}), tried: true);
    await s.drop('m1', 'bob', 'h2');
    await s.drop('m1', 'bob', 'h1');
    expect(await s.lastSeq('m1', 'bob'), 1);
    expect(await chosen(s), {0});
  });

  test('they go with their message: deleted for everyone or hidden', () async {
    for (final gone in <Future<void> Function(DriftMessageStore store)>[
      (store) => store.upsertAll([
        msg('m1', body: '', deletion: MessageDeletion.placeholder),
      ]),
      (store) => store.remove('m1'),
    ]) {
      final store = open();
      final s = DriftBallotStore(store);
      await store.upsertAll([msg('m1', body: 'Lunch?')]);
      await put(s, ballot(1, {0}));
      await store.upsertAll([msg('m1', body: 'Lunch?')]);
      expect(await chosen(s), {0}, reason: 'an ordinary write keeps them');
      await gone(store);
      expect(await chosen(s), isNull);
      await store.close();
    }
  });

  test('the time everything was taken in is kept', () async {
    final s = DriftBallotStore(open());
    expect(await s.takenUntil(), isNull);
    final at = DateTime.utc(2026, 12, 26, 1, 2, 3, 4, 5);
    await s.saveTakenUntil(at);
    expect(await s.takenUntil(), at);
  });

  for (final version in [6, 7]) {
    test(
      'a version $version file is upgraded and keeps its messages',
      () async {
        final before = open();
        await before.upsertAll([msg('m1', body: 'Lunch?')]);
        await before.run<void>(null, (db) async {
          await db.customStatement('DROP TRIGGER poll_ballots_ad');
          await db.customStatement('DROP TRIGGER poll_ballots_au');
          await db.customStatement('DROP TABLE poll_ballots');
          await db.customStatement(
            'ALTER TABLE push_inbox DROP COLUMN content',
          );
          await db.customStatement(
            'ALTER TABLE send_queue DROP COLUMN locked_for',
          );
          await db.customStatement('PRAGMA user_version = $version');
        });
        await before.close();
        final store = open();
        expect([for (final m in await store.newest('c1')) m.id], ['m1']);
        final s = DriftBallotStore(store);
        await put(s, ballot(1, {0}));
        expect(await chosen(s), {0});
        await store.remove('m1');
        expect(await chosen(s), isNull, reason: 'the triggers came with it');
      },
    );
  }

  test(
    'a closed store: reads are empty, a write says that it failed',
    () async {
      final store = open();
      final s = DriftBallotStore(store);
      await store.close();
      final failed = throwsA(isA<StoreWriteException>());
      await expectLater(put(s, ballot(1, {0})), failed);
      await expectLater(s.accept('m1', 'bob', 'h1'), failed);
      expect(await s.ofChat('c1'), isEmpty);
    },
  );
}

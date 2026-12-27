import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_draft_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'store_harness.dart';
import '../../../../support/store_asked.dart';

late StoreHarness h;
late String key;
final opened = <DriftMessageStore>[];

/// Open a message store for the given owner, using the shared key.
DriftMessageStore open([String owner = 'owner-1']) {
  final s = h.open(owner: owner, key: key);
  opened.add(s);
  return s;
}

/// Save a draft with the given reply id (if any).
Future<void> put(DriftMessageStore s, String owner, {String? reply}) =>
    DriftDraftStore(s).save(owner, 'c1', 'half typed', reply);

/// Count rows in the drafts table.
Future<int> draftRows(DriftMessageStore s) => s.run<int>(-1, (db) async {
  final row = await db
      .customSelect('SELECT count(*) AS n FROM drafts')
      .getSingle();
  return row.read<int>('n');
});

void main() {
  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    opened.clear();
    addTearDown(() async {
      for (final s in opened) {
        await s.close();
      }
    });
  });

  test(
    'text and reply come back when the app was killed (never closed)',
    () async {
      final s1 = open();
      await s1.reconcilePage(
        'c1',
        [msg('m1', body: 'question')],
        asked: await s1.heldIds('c1'),
        reachedStart: true,
      );
      await put(s1, 'owner-1', reply: 'm1');
      final d = await DriftDraftStore(open()).load('owner-1', 'c1');
      expect(d?.text, 'half typed');
      expect(d?.replyTo?.id, 'm1');
      expect(d?.replyTo?.body, 'question');
    },
  );

  test('upgrade from version 5 keeps the rows and can keep drafts', () async {
    final s1 = open();
    await s1.reconcilePage(
      'c1',
      [msg('m1', body: 'question')],
      asked: await s1.heldIds('c1'),
      reachedStart: true,
    );
    await s1.run<void>(null, (db) async {
      await db.customStatement('DROP TABLE drafts');
      await db.customStatement('PRAGMA user_version = 5');
    });
    await s1.close();
    final s2 = open();
    final v = await s2.run<int>(-1, (db) async {
      final row = await db.customSelect('PRAGMA user_version').getSingle();
      return row.read<int>('user_version');
    });
    expect(v, 7);
    await put(s2, 'owner-1', reply: 'm1');
    final d = await DriftDraftStore(s2).load('owner-1', 'c1');
    expect(d?.text, 'half typed');
    expect(d?.replyTo?.body, 'question', reason: 'the old message row is gone');
  });

  test(
    'another account sees nothing and its store refuses the first one',
    () async {
      final s1 = open();
      await put(s1, 'owner-1');
      await s1.close();
      final s2 = open('owner-2');
      expect(await DriftDraftStore(s2).load('owner-2', 'c1'), isNull);
      try {
        await DriftDraftStore(s2).save('owner-1', 'c1', 'stale write', null);
      } catch (_) {}
      expect(
        await draftRows(s2),
        0,
        reason: 'a row of another account is on the phone',
      );
    },
  );

  test('a write still waiting at sign-out never lands', () async {
    final s1 = open();
    final waiting = put(s1, 'owner-1').catchError((_) {});
    await s1.clear();
    await waiting;
    final s2 = open();
    expect(await draftRows(s2), 0, reason: 'the waiting write landed');
  });
}

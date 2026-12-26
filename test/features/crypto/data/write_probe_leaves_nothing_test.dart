import 'package:flutter_test/flutter_test.dart';

import 'drift_session_engine_test.dart' show Phone;

Future<String> metaDump(Phone p) =>
    p.store.run<String>('unreadable', (db) async {
      final rows = await db.customSelect('SELECT * FROM meta').get();
      return rows.map((r) => r.data.values.join('|')).join('\n');
    });

void main() {
  test('a good write probe leaves no probe row behind', () async {
    final alice = await Phone.make('u1');
    expect(await alice.engine.canWrite(), isTrue);
    final dump = await metaDump(alice);
    expect(dump, isNot(contains('write_probe')));
  });

  test(
    'a probe whose delete fails answers false and leaves no probe row behind',
    () async {
      final alice = await Phone.make('u1');
      await alice.store.run<void>(null, (db) async {
        await db.customStatement(
          "CREATE TRIGGER no_del BEFORE DELETE ON meta BEGIN SELECT RAISE(ABORT, 'disk full'); END",
        );
      });
      expect(await alice.engine.canWrite(), isFalse);
      final dump = await metaDump(alice);
      expect(dump, isNot(contains('write_probe')));
    },
  );
}

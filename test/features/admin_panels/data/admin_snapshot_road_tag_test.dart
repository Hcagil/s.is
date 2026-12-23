import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/drift_admin_snapshot_store.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:drift/drift.dart' show Variable;

import '../../chat/data/store/store_harness.dart';

void main() {
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
  });

  DriftMessageStore messages([String owner = 'owner-1']) =>
      h.open(owner: owner, key: key);

  List<String> ids(AdminSnapshot s) => [
    for (final i in s.toJson()['items'] as List) (i as Map)['id'] as String,
  ];

  /// Written by the installed version (8d9e054a) and copied here.
  const installed =
      '{"epoch":1,"lastId":100,"snapshot":{"cursor":7,"truncated":false,"items":['
      '{"id":"q:1","kind":"question","seq":1,"removed":false,"fields":{"id":"1"}},'
      '{"id":"q:2","kind":"question","seq":2,"removed":false,"fields":{"id":"2"}},'
      '{"id":"q:3","kind":"question","seq":3,"removed":false,"fields":{"id":"3"}}]}}';

  Future<String> raw() async => messages().run<String>('', (db) async {
    final row = await db
        .customSelect("SELECT value FROM meta WHERE key = 'admin_snapshot'")
        .get();
    return row.single.read<String>('value');
  });

  Future<void> put(String json) async {
    final n = await messages().run<int>(
      0,
      (db) => db.customUpdate(
        'UPDATE meta SET value = ? WHERE key = \'admin_snapshot\'',
        variables: [Variable.withString(json)],
      ),
    );
    expect(n, 1, reason: 'setup: the saved value was replaced');
  }

  Future<DriftAdminSnapshotStore> seeded(String json) async {
    final store = DriftAdminSnapshotStore(messages());
    await store.save(
      AdminSavedSnapshot(
        epoch: 9,
        lastId: 9,
        snapshot: AdminSnapshot.full([], cursor: 1, truncated: false),
      ),
    );
    await put(json);
    return DriftAdminSnapshotStore(messages());
  }

  test('the value of the installed version opens with every row and belongs to the cloud road', () async {
    final loaded = await (await seeded(installed)).load();
    expect(loaded, isNotNull);
    expect(loaded!.epoch, 1);
    expect(loaded.lastId, 100);
    expect(loaded.rail, AdminRail.cloud);
    expect(ids(loaded.snapshot), ['q:1', 'q:2', 'q:3']);
  });

  test('the road is saved and loaded', () async {
    final store = DriftAdminSnapshotStore(messages());
    for (final rail in AdminRail.values) {
      await store.save(
        AdminSavedSnapshot(
          epoch: 1,
          lastId: 5,
          rail: rail,
          snapshot: AdminSnapshot.full([], cursor: 1, truncated: false),
        ),
      );
      expect((await store.load())!.rail, rail);
    }
  });

  final damaged = {
    'text instead of a number in lastId': ('"lastId":100', '"lastId":"x"'),
    'text instead of a number in epoch': ('"epoch":1', '"epoch":"x"'),
    'no lastId': ('"lastId":100,', ''),
    'cut in the middle': (']}', ''),
  };

  for (final entry in damaged.entries) {
    test('damaged value, ${entry.key}: no crash, nothing is skipped', () async {
      final from = entry.value.$1;
      final to = entry.value.$2;
      final json = installed.replaceFirst(from, to);
      expect(json, isNot(installed), reason: 'setup: the damage is in');
      final loaded = await (await seeded(json)).load();
      expect(loaded, isNull, reason: 'the app reads from the start');
    });
  }

  test(
    'an unknown road tag does not crash and is never the direct road',
    () async {
      final store = DriftAdminSnapshotStore(messages());
      await store.save(
        AdminSavedSnapshot(
          epoch: 1,
          lastId: 5,
          rail: AdminRail.direct,
          snapshot: AdminSnapshot.full([], cursor: 1, truncated: false),
        ),
      );
      final json = await raw();
      final tag = AdminRail.direct.name;
      expect(json, contains(tag), reason: 'setup: the tag is in');
      final loaded = await (await seeded(json.replaceAll('"$tag"', '"moon"')))
          .load();
      expect(loaded?.rail, isNot(AdminRail.direct));
    },
  );
}

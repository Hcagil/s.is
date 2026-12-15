import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';
import 'package:sis/core/failure.dart';

import 'admin_fakes.dart';

void main() {
  late FakeAdminRepository repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late ProviderContainer c;
  late AdminPanelsController ctrl;

  Future<void> openIt() => ctrl.open('reason');

  AdminPanelsState st() => c.read(adminPanelsProvider);

  List<String> ids() => [
    for (final i in st().snapshot.toJson()['items'] as List)
      (i as Map)['id'] as String,
  ];

  int resyncs() => repo.sent.where((m) => m['kind'] == 'resync').length;

  setUp(() {
    repo = FakeAdminRepository();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore();
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminClockProvider.overrideWithValue(() => DateTime.utc(2026, 1, 1)),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  // (T1) no saved snapshot, all rows stale -> resync asked, no failure
  test('no snapshot, all rows stale -> resync asked, no failure', () async {
    repo.downSeq[1] = 5;
    repo.fetchQueue = [
      [
        snapRow(1, 3, cursor: 5, items: [qItem('Q-OLD')]),
        deltaRow(2, 4, cursor: 6, items: [qItem('Q-NEW')]),
      ],
    ];
    await openIt(); // open() fetches the queued batch
    expect(ids(), isEmpty);
    expect(st().failure, isNull);
    expect(resyncs(), 1);
  });

  // (T2) with saved snapshot, all rows stale -> DeniedFailure
  test('saved snapshot, all rows stale -> DeniedFailure', () async {
    store.saved = AdminSavedSnapshot(
      epoch: 1,
      lastId: 9,
      snapshot: AdminSnapshot.full([qItem('Q-5')], cursor: 4, truncated: false),
    );
    repo.downSeq[1] = 5;
    repo.fetchQueue = [
      [
        snapRow(1, 3, cursor: 5, items: [qItem('Q-OLD')]),
        deltaRow(2, 4, cursor: 6, items: [qItem('Q-NEW')]),
      ],
    ];
    await openIt();
    // open() fetches the queued batch; a later empty refresh would clear it.
    expect(st().failure, isA<DeniedFailure>());
  });

  // (T3) rate limit with stale rows, resyncs counted once per minute
  test('rate limit with stale rows, resyncs counted once per minute', () async {
    // mutable clock
    DateTime now = DateTime.utc(2026, 1, 1, 12);
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);

    repo.downSeq[1] = 5;

    // helper to queue a stale batch
    void queueStale() {
      repo.fetchQueue = [
        [
          snapRow(1, 3, cursor: 5, items: [qItem('Q-OLD')]),
          deltaRow(2, 4, cursor: 6, items: [qItem('Q-NEW')]),
        ],
      ];
    }

    queueStale();
    await openIt(); // open() fetches the first stale batch
    expect(resyncs(), 1);
    expect(st().failure, isNull);
    for (var i = 0; i < 3; i++) {
      queueStale();
      await ctrl.refresh();
      expect(resyncs(), 1);
      expect(st().failure, isNull);
    }

    // advance time by 2 minutes
    now = now.add(const Duration(minutes: 2));
    queueStale();
    await ctrl.refresh();
    expect(resyncs(), 2);
    expect(st().failure, isNull);
  });
}

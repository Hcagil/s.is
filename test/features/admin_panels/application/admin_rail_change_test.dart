import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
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
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  test('rail change resets the cursor and sends one resync', () async {
    // Setup a fetch that moves the cursor past 0
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [qItem('Q-1')]),
      ],
    ];
    await openIt();
    await ctrl.refresh(); // initial refresh to set cursor to 5

    // Now simulate a rail change
    repo.statusResult = const Ok(
      AdminStatus(
        AdminLinkPhase.linked,
        epoch: 1,
        rail: AdminRail.direct,
        railChanged: true,
      ),
    );
    repo.fetchCalls.clear();
    final n = resyncs();
    await ctrl.refresh();

    expect(repo.fetchCalls.first, 0);
    expect(resyncs(), n + 1);
  });

  test('same rail change seen twice sends no second resync', () async {
    // First rail change
    repo.statusResult = const Ok(
      AdminStatus(
        AdminLinkPhase.linked,
        epoch: 1,
        rail: AdminRail.direct,
        railChanged: true,
      ),
    );
    final n = resyncs();
    await ctrl.refresh();
    expect(resyncs(), n + 1);

    // Second same rail change
    await ctrl.refresh();
    expect(resyncs(), n + 1);
  });

  test('no rail change -> no extra resync', () async {
    // No railChanged flag
    repo.statusResult = const Ok(
      AdminStatus(
        AdminLinkPhase.linked,
        epoch: 1,
        rail: AdminRail.cloud,
        railChanged: false,
      ),
    );
    final n = resyncs();
    await ctrl.refresh();
    await ctrl.refresh();
    await ctrl.refresh();
    // The first refresh always asks one resync; a refresh without a rail change adds none.
    expect(resyncs(), n + 1);
  });
}

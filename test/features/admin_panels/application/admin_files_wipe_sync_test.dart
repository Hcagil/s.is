import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';

AdminItem fileItem(String id) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {...testPointer().toJson(), 'kind': 'file', 'v': 1},
);

final dashboardItem = AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
);

AdminFileEntry storedEntry() => AdminFileEntry(
  id: 'f1',
  dir: AdminFileDir.down,
  name: 'a.txt',
  size: 100,
  state: AdminFileState.ready,
  at: testNowSeconds,
  localPath: '/tmp/in/old.bin',
  pointer: testPointer(),
);

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late AdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;

  // Builds the container; call after the test has set up repo/store.
  void start([AdminFileStore? s]) {
    store = s ?? store;
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    c.listen(adminFilesProvider, (_, _) {});
    ctrl = c.read(adminFilesProvider.notifier);
  }

  setUp(() {
    repo = FakeAdminRepository();
    transfer = FakeAdminFileTransfer();
    store = MemoryAdminFileStore();
  });

  test('T1 wipe clears state synchronously', () async {
    transfer.receiveResult = const Ok('/tmp/in/x.bin');
    start();
    await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
    await settle();
    expect(c.read(adminFilesProvider).length, 1);
    final w = ctrl.wipe();
    expect(c.read(adminFilesProvider), isEmpty);
    await w;
  });

  test('T2 new ingest right after an un-awaited wipe is kept', () async {
    transfer.receiveResult = const Ok('/tmp/in/x.bin');
    start();
    await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
    await settle();
    final w = ctrl.wipe();
    transfer.receiveResult = const Ok('/tmp/in/new.bin');
    await ctrl.ingest([fileItem('f2')], bridgeUid: bridge);
    await w;
    await settle();
    final state = c.read(adminFilesProvider);
    expect(state.length, 1);
    final entry = state.single;
    expect(entry.id, 'f2');
    expect(entry.state, AdminFileState.ready);
    expect(entry.localPath, '/tmp/in/new.bin');
    expect(transfer.deletedFiles, contains('/tmp/in/x.bin'));
    expect(transfer.deletedFiles, isNot(contains('/tmp/in/new.bin')));
    final stored = await store.load();
    expect(stored.length, 1);
    expect(stored.single.id, 'f2');
  });

  test(
    'T3 epoch change through panels refresh keeps a new-epoch file',
    () async {
      repo.fetchQueue = [
        [
          snapRow(1, 1, cursor: 5, items: [dashboardItem]),
        ],
      ];
      start();
      final panels = c.read(adminPanelsProvider.notifier);
      await panels.open('r');
      await panels.refresh();
      transfer.receiveResult = const Ok('/tmp/in/x.bin');
      await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
      await settle();

      repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.linked, epoch: 2),
      );
      repo.fetchQueue = [
        [
          AdminRow(
            id: 2,
            epoch: 2,
            seq: 1,
            message: AdminSnapshotPart(
              id: 's2',
              part: 1,
              parts: 1,
              cursor: 5,
              truncated: false,
              items: [dashboardItem],
              results: const [],
              files: [fileItem('f2')],
            ),
          ),
        ],
      ];
      transfer.receiveResult = const Ok('/tmp/in/new.bin');
      await panels.refresh();
      await settle();

      final state = c.read(adminFilesProvider);
      expect(state.length, 1);
      final entry = state.single;
      expect(entry.id, 'f2');
      expect(entry.state, AdminFileState.ready);
      expect(entry.localPath, '/tmp/in/new.bin');
      expect(transfer.deletedFiles, contains('/tmp/in/x.bin'));
      expect(transfer.deletedFiles, isNot(contains('/tmp/in/new.bin')));
    },
  );
}

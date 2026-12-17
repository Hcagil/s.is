import 'dart:async';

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

class _SlowStore implements AdminFileStore {
  final Completer<List<AdminFileEntry>> gate = Completer();
  List<AdminFileEntry> saved = [];
  @override
  Future<List<AdminFileEntry>> load() => gate.future;
  @override
  Future<void> save(List<AdminFileEntry> es) async => saved = List.of(es);
  @override
  Future<void> clear() async => saved = [];
}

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

  test('M1a cold start unlinked wipes stored files', () async {
    await store.save([storedEntry()]);
    repo.statusResult = const Ok(
      AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
    );
    start();
    await c.read(adminPanelsProvider.notifier).open('r');
    await settle();
    expect(transfer.wipes, greaterThanOrEqualTo(1));
    expect(await store.load(), isEmpty);
    expect(c.read(adminFilesProvider), isEmpty);
  });

  test('M1b new link epoch while linked wipes files', () async {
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
    final before = transfer.wipes;
    repo.statusResult = const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 2));
    repo.fetchQueue = [
      [snapRow(2, 1, cursor: 5, items: [])],
    ];
    await panels.refresh();
    await settle();
    expect(transfer.wipes, greaterThan(before));
    expect(c.read(adminFilesProvider), isEmpty);
    expect(await store.load(), isEmpty);
  });

  test(
    'M2a wipe while a receive is pending leaves no file and no entry',
    () async {
      start();
      transfer.receiveHold = Completer<Result<String>>();
      unawaited(ctrl.ingest([fileItem('f1')], bridgeUid: bridge));
      await settle();
      await ctrl.wipe();
      transfer.receiveHold!.complete(const Ok('/tmp/in/late.bin'));
      await settle();
      expect(transfer.deletedFiles, contains('/tmp/in/late.bin'));
      expect(c.read(adminFilesProvider), isEmpty);
      expect(await store.load(), isEmpty);
    },
  );

  test('M2b wipe while the store load is pending restores nothing', () async {
    final slow = _SlowStore();
    start(slow);
    final wiped = ctrl.wipe();
    slow.gate.complete([storedEntry()]);
    await wiped;
    await settle();
    expect(c.read(adminFilesProvider), isEmpty);
    expect(slow.saved, isEmpty);
    expect(transfer.receives, isEmpty);
  });

  test(
    'L4 a pointer first seen without bridge uid is downloadable later',
    () async {
      start();
      transfer.receiveResult = const Ok('/tmp/in/x.bin');
      await ctrl.ingest([fileItem('f1')]);
      expect(
        c.read(adminFilesProvider).single.state,
        AdminFileState.updateNeeded,
      );
      await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
      await settle();
      expect(c.read(adminFilesProvider).single.state, AdminFileState.ready);
      expect(transfer.receives.length, 1);
    },
  );
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';
const hex = '0123456789abcdef0123456789abcdef';

AdminItem fileItem(
  String id,
  AdminFilePointer p, {
  bool removed = false,
  String kind = 'file',
  int v = 1,
}) => AdminItem(
  id: id,
  kind: kind,
  seq: 1,
  removed: removed,
  fields: {...p.toJson(), 'kind': 'file', 'v': v},
);

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late MemoryAdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;

  List<AdminFileEntry> entries() => c.read(adminFilesProvider);
  Future<void> pump() => Future<void>.delayed(Duration.zero);

  // The download takes the bridge uid from the open snapshot's dashboard.
  Future<void> seedBridge() async {
    final dash = AdminItem(
      id: 'dashboard',
      kind: 'dashboard',
      seq: 1,
      removed: false,
      fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
    );
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash]),
      ],
    ];
    await c.read(adminPanelsProvider.notifier).open('r');
    await c.read(adminPanelsProvider.notifier).refresh();
  }

  // Builds the container; call after the test has set up repo/store.
  void start() {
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

  test('S1 expiry on load clears the pointer', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(exp: testNowSeconds - 1),
    );
    await store.save([entry]);

    start();
    await seedBridge();
    await pump();

    expect(entries().single.state, AdminFileState.expired);
    expect(entries().single.pointer, isNull);
    expect(transfer.receives, isEmpty);
  });

  test('S2 wipe stops the load loop', () async {
    final entryA = AdminFileEntry(
      id: 'a',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    final entryB = AdminFileEntry(
      id: 'b',
      dir: AdminFileDir.down,
      name: 'b.txt',
      size: 200,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(path: '$bridge/fedcba9876543210fedcba9876543210'),
    );
    await store.save([entryA, entryB]);

    transfer.receiveHold = Completer<Result<String>>();
    start();
    await pump();

    expect(transfer.receives.length, 1);
    await ctrl.wipe();
    transfer.receiveHold!.complete(const Ok('/tmp/in/x.bin'));
    await pump();

    expect(transfer.receives.length, 1);
    expect(entries(), isEmpty);
  });

  test('S3 duplicate id in one batch', () async {
    start();
    await seedBridge();
    await ctrl.ingest(
      [
        fileItem('f1', testPointer()),
        fileItem('f1', testPointer()),
      ],
      bridgeUid: bridge,
    );
    await pump();

    expect(entries().length, 1);
    expect(transfer.receives.length, 1);
  });

  test('S4 newer version does not replace an updateNeeded entry', () async {
    start();
    await seedBridge();
    await ctrl.ingest([fileItem('f1', testPointer())]); // no bridgeUid
    await pump();
    expect(entries().single.state, AdminFileState.updateNeeded);

    await ctrl.ingest(
      [fileItem('f1', testPointer(), v: 2)],
      bridgeUid: bridge,
    );
    await pump();

    expect(entries().single.state, AdminFileState.updateNeeded);
    expect(transfer.receives, isEmpty);
  });

  test('S5 valid pointer replaces an updateNeeded entry', () async {
    start();
    await seedBridge();
    await ctrl.ingest([fileItem('f1', testPointer())]); // no bridgeUid
    await pump();
    expect(entries().single.state, AdminFileState.updateNeeded);

    await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
    await pump();

    expect(
      entries().single.state,
      anyOf([AdminFileState.ready, AdminFileState.receiving]),
    );
    expect(transfer.receives.length, 1);
  });
}

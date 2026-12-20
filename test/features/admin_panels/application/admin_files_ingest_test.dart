import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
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

  setUp(() {
    repo = FakeAdminRepository();
    transfer = FakeAdminFileTransfer();
    store = MemoryAdminFileStore();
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
  });

  test('1 valid item with bridgeUid downloads and becomes ready', () async {
    await seedBridge();
    transfer.receiveHold = Completer<Result<String>>();
    final done = ctrl.ingest([
      fileItem('f1', testPointer()),
    ], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.receiving);
    expect(transfer.receives.single.bridgeUid, bridge);
    expect(transfer.receives.single.p.path, '$bridge/$hex');
    transfer.receiveHold!.complete(const Ok('/tmp/in/x.bin'));
    await done;
    expect(entries().single.state, AdminFileState.ready);
    expect(entries().single.localPath, '/tmp/in/x.bin');
  });

  test(
    '1b ingest without a dashboard bridge uid uses the ingest uid',
    () async {
      await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
      await pump();
      expect(transfer.receives.single.bridgeUid, bridge);
    },
  );

  test('2 no bridgeUid gives updateNeeded and no download', () async {
    await ctrl.ingest([fileItem('f1', testPointer())]);
    await pump();
    expect(entries().single.state, AdminFileState.updateNeeded);
    expect(transfer.receives, isEmpty);
  });

  test(
    '3 path under another uuid with bridgeUid gives no entry or download',
    () async {
      await ctrl.ingest([
        fileItem(
          'f1',
          testPointer(path: 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee/$hex'),
        ),
      ], bridgeUid: bridge);
      await pump();
      expect(entries(), isEmpty);
      expect(transfer.receives, isEmpty);
    },
  );

  test('4 truncated path with bridgeUid gives no entry or download', () async {
    await ctrl.ingest([
      fileItem('f1', testPointer(path: '$bridge/${hex.substring(0, 31)}')),
    ], bridgeUid: bridge);
    await pump();
    expect(entries(), isEmpty);
    expect(transfer.receives, isEmpty);
  });

  test(
    '5 same item ingested twice results in single entry and single download',
    () async {
      await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
      await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
      await pump();
      expect(entries().length, 1);
      expect(transfer.receives.length, 1);
    },
  );

  test('6 item with v:2 gives updateNeeded and no download', () async {
    await ctrl.ingest([fileItem('f1', testPointer(), v: 2)], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.updateNeeded);
    expect(transfer.receives, isEmpty);
  });

  test('7a exp in past gives expired state and no download', () async {
    await ctrl.ingest([
      fileItem('f1', testPointer(exp: testNowSeconds - 1)),
    ], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.expired);
    expect(transfer.receives, isEmpty);
  });

  test('7b exp far future removes entry', () async {
    await ctrl.ingest([
      fileItem('f1', testPointer(exp: testNowSeconds + 8 * 86400)),
    ], bridgeUid: bridge);
    await pump();
    expect(entries(), isEmpty);
  });

  test('8a removed item gives no entry', () async {
    await ctrl.ingest([
      fileItem('f1', testPointer(), removed: true),
    ], bridgeUid: bridge);
    await pump();
    expect(entries(), isEmpty);
  });

  test('8b kind question gives no entry', () async {
    await ctrl.ingest([
      fileItem('f1', testPointer(), kind: 'question'),
    ], bridgeUid: bridge);
    await pump();
    expect(entries(), isEmpty);
  });

  test('9 network failure during download sets state failed', () async {
    transfer.receiveResult = const Err(NetworkFailure('x'));
    await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.failed);
  });

  test('10 not allowed failure during download sets state failed', () async {
    transfer.receiveResult = const Err(NotAllowedFailure());
    await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.failed);
  });

  test('11 retry after failure downloads again and becomes ready', () async {
    transfer.receiveResult = const Err(NetworkFailure('x'));
    await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.failed);
    transfer.receiveResult = const Ok('/tmp/in/r.bin');
    await ctrl.retry(entries().single.id);
    await pump();
    expect(entries().single.state, AdminFileState.ready);
    expect(transfer.receives.length, 2);
  });

  test('12 wipe removes ready entry and deletes file', () async {
    transfer.receiveResult = const Ok('/tmp/in/file.bin');
    await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
    await pump();
    expect(entries().single.state, AdminFileState.ready);
    await ctrl.wipe();
    expect(entries(), isEmpty);
    expect(transfer.wipes, 1);
    expect(transfer.deletedFiles, contains('/tmp/in/file.bin'));
    expect(await store.load(), isEmpty);
  });

  test('13 stored ready entry does not contain pointer key string', () async {
    transfer.receiveResult = const Ok('/tmp/in/file.bin');
    await ctrl.ingest([fileItem('f1', testPointer())], bridgeUid: bridge);
    await pump();
    final json = jsonEncode(
      (await store.load()).map((e) => e.toJson()).toList(),
    );
    expect(
      json,
      isNot(contains('AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=')),
    );
  });
}

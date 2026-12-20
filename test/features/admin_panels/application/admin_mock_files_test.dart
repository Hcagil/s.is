import 'dart:async';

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
const hex2 = 'fedcba9876543210fedcba9876543210';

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

AdminItem mockItem(
  String id,
  int n,
  String name, {
  String h = hex,
  String? conv = 'c1',
}) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(
      path: '$bridge/$h',
      name: 'mock.zip',
      mime: 'application/zip',
      conv: conv,
    ).toJson(),
    'view': 'preview',
    'mock': n,
    'mockName': name,
    'kind': 'file',
    'v': 1,
  },
);

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late MemoryAdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;

  List<AdminFileEntry> entries() => c.read(adminFilesProvider);
  Future<void> pump() => Future<void>.delayed(Duration.zero);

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

  test('1 mock arrives as a file in its Talk conversation', () async {
    await seedBridge();
    transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await ctrl.ingest([mockItem('f1', 12, 'Login screen')], bridgeUid: bridge);
    await pump();
    final e = entries().single;
    expect(e.state, AdminFileState.ready);
    expect(e.conv, 'c1');
    expect(e.isMock, true);
    expect(e.mock, 12);
    expect(e.mockName, 'Login screen');
    expect(e.opensPreview, true);
    expect(e.localPath, '/tmp/in/a.zip');
  });

  test(
    '2 the same number replaces the older one and deletes its zip',
    () async {
      await seedBridge();
      transfer.receiveResult = const Ok('/tmp/in/a.zip');
      await ctrl.ingest([
        mockItem('f1', 12, 'Login screen'),
      ], bridgeUid: bridge);
      await pump();
      transfer.receiveResult = const Ok('/tmp/in/b.zip');
      await ctrl.ingest([
        mockItem('f2', 12, 'Login v2', h: hex2),
      ], bridgeUid: bridge);
      await pump();
      final es = entries().where((e) => e.mock == 12).toList();
      expect(es.length, 1);
      expect(es.single.id, 'f2');
      expect(es.single.mockName, 'Login v2');
      expect(transfer.deletedFiles, contains('/tmp/in/a.zip'));
      expect(transfer.deletedFiles, isNot(contains('/tmp/in/b.zip')));
    },
  );

  test('3 replacement waits until the new download is ready', () async {
    await seedBridge();
    transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await ctrl.ingest([mockItem('f1', 12, 'Login screen')], bridgeUid: bridge);
    await pump();
    transfer.receiveHold = Completer<Result<String>>();
    final done = ctrl.ingest([
      mockItem('f2', 12, 'Login v2', h: hex2),
    ], bridgeUid: bridge);
    await pump();
    expect(entries().map((e) => e.id).toSet(), {'f1', 'f2'});
    expect(transfer.deletedFiles, isEmpty);
    transfer.receiveHold!.complete(const Ok('/tmp/in/b.zip'));
    await done;
    expect(entries().map((e) => e.id).toSet(), {'f2'});
    expect(transfer.deletedFiles, contains('/tmp/in/a.zip'));
  });

  test('4 a failed new download keeps the older one', () async {
    await seedBridge();
    transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await ctrl.ingest([mockItem('f1', 12, 'Login screen')], bridgeUid: bridge);
    await pump();
    transfer.receiveResult = const Err(NetworkFailure('x'));
    await ctrl.ingest([
      mockItem('f2', 12, 'Login v2', h: hex2),
    ], bridgeUid: bridge);
    await pump();
    final f1 = entries().singleWhere((e) => e.id == 'f1');
    expect(f1.state, AdminFileState.ready);
    expect(f1.isMock, true);
    expect(transfer.deletedFiles, isEmpty);
  });

  test('5 a different number keeps both', () async {
    await seedBridge();
    transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await ctrl.ingest([mockItem('f1', 12, 'Login screen')], bridgeUid: bridge);
    await pump();
    transfer.receiveResult = const Ok('/tmp/in/b.zip');
    await ctrl.ingest([
      mockItem('f2', 13, 'Other', h: hex2),
    ], bridgeUid: bridge);
    await pump();
    final es = entries();
    expect(es.length, 2);
    expect(es.map((e) => e.mock).toSet(), {12, 13});
    expect(transfer.deletedFiles, isEmpty);
  });

  test('6 deleteMock removes the entry and its zip', () async {
    await seedBridge();
    transfer.receiveResult = const Ok('/tmp/in/a.zip');
    await ctrl.ingest([mockItem('f1', 12, 'Login screen')], bridgeUid: bridge);
    await pump();
    await ctrl.deleteMock('f1');
    expect(entries(), isEmpty);
    expect(transfer.deletedFiles, contains('/tmp/in/a.zip'));
  });

  test('7 deleteMock ignores a normal file', () async {
    await seedBridge();
    transfer.receiveResult = const Ok('/tmp/in/c.bin');
    await ctrl.ingest([fileItem('f3', testPointer())], bridgeUid: bridge);
    await pump();
    await ctrl.deleteMock('f3');
    expect(entries().map((e) => e.id).toSet(), {'f3'});
    expect(transfer.deletedFiles, isEmpty);
  });
}

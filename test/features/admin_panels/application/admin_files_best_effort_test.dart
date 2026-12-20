import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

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

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));

class _DeleteThrows extends FakeAdminFileTransfer {
  @override
  Future<void> deleteFile(String path) async {
    deletedFiles.add(path);
    throw StateError('/data/SECRET-leak-77.bin');
  }

  @override
  Future<void> deleteObject(String path) async {
    deletedObjects.add(path);
    throw StateError('/data/SECRET-leak-77.bin');
  }
}

class _SaveThrows implements AdminFileStore {
  int saves = 0;

  @override
  Future<void> save(List<AdminFileEntry> e) async {
    saves++;
    throw StateError('/data/SECRET-leak-77.bin');
  }

  @override
  Future<List<AdminFileEntry>> load() async => <AdminFileEntry>[];

  @override
  Future<void> clear() async {}
}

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

  test('B1 send ok survives a failed keepSent', () async {
    transfer = FakeAdminFileTransfer()
      ..keepSentResult = const Err(NetworkFailure('x'));
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
      ),
    );
    start();
    final result = await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    expect(result, isNull);
    expect(transfer.kept, ['/p/a.txt']);
    expect(repo.sent.length, 1);
  });

  test('B2 send failure keeps its own error when deleting the uploaded object fails', () async {
    transfer = _DeleteThrows();
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
      ),
    );
    repo.sendResult = const Err(NetworkFailure('x'));
    start();
    final result = await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    expect(result, isA<Failure>());
    expect(result, isA<NetworkFailure>());
    expect(transfer.deletedObjects.isNotEmpty, true);
    expect(c.read(adminFilesProvider).single.state, AdminFileState.failed);
  });

  test('B3 download ok after a wipe survives a failed delete', () async {
    transfer = _DeleteThrows();
    transfer.receiveHold = Completer<Result<String>>();
    start();
    final done = ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
    await settle();
    await ctrl.wipe();
    transfer.receiveHold!.complete(const Ok('/tmp/in/late.bin'));
    await expectLater(done, completes);
    await settle();
    expect(transfer.deletedFiles, contains('/tmp/in/late.bin'));
    expect(c.read(adminFilesProvider), isEmpty);
  });

  test('B4 send ok survives a failed save of the file list', () async {
    store = _SaveThrows();
    transfer = FakeAdminFileTransfer();
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
      ),
    );
    start(store);
    final result = await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    expect(result, isNull);
    expect((store as _SaveThrows).saves, greaterThan(0));
  });

  test('B5 download ok survives a failed save', () async {
    store = _SaveThrows();
    transfer = FakeAdminFileTransfer();
    transfer.receiveResult = const Ok('/tmp/in/a.bin');
    start(store);
    await expectLater(
      ctrl.ingest([fileItem('f1')], bridgeUid: bridge),
      completes,
    );
    expect(c.read(adminFilesProvider).single.state, AdminFileState.ready);
    expect((store as _SaveThrows).saves, greaterThan(0));
  });

  test(
    'B6 all keep and save work: send returns null and keeps the source copy',
    () async {
      transfer = FakeAdminFileTransfer();
      transfer.uploadResult = Ok(
        testPointer(
          dir: AdminFileDir.up,
          path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
        ),
      );
      store = MemoryAdminFileStore();
      start();
      final result = await ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      );
      expect(result, isNull);
      expect(transfer.kept, ['/p/a.txt']);
    },
  );
}

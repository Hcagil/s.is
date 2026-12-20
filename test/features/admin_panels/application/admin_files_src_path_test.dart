import 'dart:async';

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

  test('S1 after a good send whose keepSent fails the entry is sent and srcPath is kept', () async {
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
    final entry = c.read(adminFilesProvider).single;
    expect(entry.state, AdminFileState.sent);
    expect(entry.srcPath, '/p/a.txt');
    expect(transfer.kept, ['/p/a.txt']);
  });

  test('S2 a later wipe tries to delete that source again', () async {
    transfer = FakeAdminFileTransfer()
      ..keepSentResult = const Err(NetworkFailure('x'));
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
      ),
    );
    start();
    await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    try {
      await ctrl.wipe();
    } catch (_) {}
    final count = transfer.deletedFiles.where((p) => p == '/p/a.txt').length;
    expect(count, 1);
    expect(c.read(adminFilesProvider), isEmpty);
  });

  test('S3 after a good send with a good delete srcPath is null', () async {
    transfer = FakeAdminFileTransfer();
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
      ),
    );
    start();
    await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    final entry = c.read(adminFilesProvider).single;
    expect(entry.state, AdminFileState.sent);
    expect(entry.srcPath, isNull);
    expect(transfer.kept, ['/p/a.txt']);
    expect(entry.localPath, '/tmp/admin_files/sent/a.txt');
    await ctrl.wipe();
    final countSent = transfer.deletedFiles
        .where((p) => p == '/tmp/admin_files/sent/a.txt')
        .length;
    final countSrc = transfer.deletedFiles.where((p) => p == '/p/a.txt').length;
    expect(countSent, 1);
    expect(countSrc, 0);
  });

  test('S4 generation change during an upload with a failing object delete returns NotAllowedFailure', () async {
    transfer = _DeleteThrows();
    transfer.uploadHold = Completer<Result<AdminFilePointer>>();
    start();
    final f = ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    await settle();
    try {
      await ctrl.wipe();
    } catch (_) {}
    final pointer = testPointer(
      dir: AdminFileDir.up,
      path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
    );
    transfer.uploadHold!.complete(Ok(pointer));
    final r = await f;
    expect(r, isA<NotAllowedFailure>());
    expect(transfer.deletedObjects, contains(pointer.path));
    expect(repo.sent, isEmpty);
  });
}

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

class _ThrowingTransfer extends FakeAdminFileTransfer {
  bool _first = true;
  @override
  Future<void> deleteFile(String path) async {
    deletedFiles.add(path);
    if (_first) {
      _first = false;
      throw StateError('boom');
    }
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

  test(
    'wipe runs every step and rethrows the first error when deleteFile throws',
    () async {
      transfer = _ThrowingTransfer();
      start();
      transfer.receiveResult = const Ok('/tmp/in/a.bin');
      await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
      transfer.receiveResult = const Ok('/tmp/in/b.bin');
      await ctrl.ingest([fileItem('f2')], bridgeUid: bridge);
      await settle();
      Object? err;
      try {
        await ctrl.wipe();
      } catch (e) {
        err = e;
      }
      expect(
        err,
        isA<StateError>(),
        reason: 'first error must reach the caller',
      );
      expect(
        transfer.deletedFiles.length,
        2,
        reason: 'second deleteFile must still run',
      );
      expect(transfer.wipes, 1, reason: 'transfer.wipe must still run');
      expect(c.read(adminFilesProvider), isEmpty);
      expect(await store.load(), isEmpty, reason: 'saved list must be cleared');
    },
  );

  test('upload finished after wipe sends no pointer and deletes the uploaded object', () async {
    start();
    transfer.uploadHold = Completer<Result<AdminFilePointer>>();
    unawaited(
      ctrl.send(
        path: '/p/a.txt',
        name: 'a.txt',
        mime: 'text/plain',
        size: 10,
        conv: 'c1',
      ),
    );
    await settle();
    await ctrl.wipe();
    final p = testPointer(
      dir: AdminFileDir.up,
      path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
    );
    transfer.uploadHold!.complete(Ok(p));
    await settle();
    expect(repo.sent, isEmpty, reason: 'no pointer after a wipe');
    expect(
      transfer.deletedObjects,
      contains(p.path),
      reason: 'uploaded object must be deleted',
    );
  });
}

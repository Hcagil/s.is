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

  test('KS1 after a good send the controller calls keepSent', () async {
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
    expect(transfer.kept, equals(['/p/a.txt']));
    final entry = c.read(adminFilesProvider).single;
    expect(entry.state, AdminFileState.sent);
    // localPath is the path returned by keepSent
    expect(entry.localPath, '/tmp/admin_files/sent/a.txt');
    expect(entry.srcPath, isNull);
  });

  test(
    'KS2 keepSentResult is an error the entry remains sent and srcPath kept',
    () async {
      transfer.keepSentResult = Err(const NetworkFailure('x'));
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
      expect(transfer.kept, equals(['/p/a.txt']));
      final entry = c.read(adminFilesProvider).single;
      expect(entry.state, AdminFileState.sent);
      expect(entry.srcPath, '/p/a.txt');
    },
  );

  test('KS3 failed upload the controller does not call keepSent and entry not sent', () async {
    transfer.uploadResult = Err(const NetworkFailure('x'));
    start();
    await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    expect(transfer.kept, isEmpty);
    final entry = c.read(adminFilesProvider).single;
    expect(entry.state, isNot(AdminFileState.sent));
    expect(entry.srcPath, '/p/a.txt');
  });
}

@Tags(['vmservice'])
library;

import 'dart:developer';

// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service.dart';
// ignore: depend_on_referenced_packages
import 'package:vm_service/vm_service_io.dart';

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

late VmService svc;
final records = <LogRecord>[];
List<LogRecord> fileLogs() => records
    .where((r) => (r.message?.valueAsString ?? '').startsWith('admin files '))
    .toList();
Future<void> waitForLog() =>
    Future<void>.delayed(const Duration(milliseconds: 300));
void expectNoLeak() {
  for (final s in ['SECRET-leak-77', '/p/a.txt', '/tmp/in', '/data/']) {
    expect(
      records.any((r) => (r.message?.valueAsString ?? '').contains(s)),
      isFalse,
      reason: 'log must not contain $s',
    );
  }
  expect(
    records.every(
      (r) => r.error == null || r.error!.kind == InstanceKind.kNull,
    ),
    isTrue,
    reason: 'no error object in any log',
  );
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

  setUpAll(() async {
    final uri = (await Service.getInfo()).serverWebSocketUri;
    if (uri == null) fail('run with flutter test --enable-vmservice');
    svc = await vmServiceConnectUri(uri.toString());
    svc.onLoggingEvent.listen((e) => records.add(e.logRecord!));
    await svc.streamListen(EventStreams.kLogging);
  });

  tearDownAll(() => svc.dispose());

  setUp(() {
    records.clear();
  });

  test('L1 delete failure after a good send logs its type only', () async {
    transfer = _DeleteThrows();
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
    await waitForLog();
    expect(fileLogs().length, 1);
    expect(
      fileLogs().single.message!.valueAsString,
      'admin files delete failed: StateError',
    );
    expectNoLeak();
  });

  test('L2 save failure after a good download logs its type only', () async {
    store = _SaveThrows();
    transfer = FakeAdminFileTransfer();
    transfer.receiveResult = const Ok('/tmp/in/a.bin');
    start(store);
    await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
    await waitForLog();
    expect(fileLogs(), isNotEmpty);
    for (final r in fileLogs()) {
      expect(r.message!.valueAsString, 'admin files save failed: StateError');
    }
    expectNoLeak();
  });

  test('L3 control no failure no best-effort log', () async {
    transfer = FakeAdminFileTransfer();
    transfer.uploadResult = Ok(
      testPointer(
        dir: AdminFileDir.up,
        path: '11111111-2222-4333-8444-555555555555/up0123456789abcdef0123456789abcd',
      ),
    );
    store = MemoryAdminFileStore();
    start();
    await ctrl.send(
      path: '/p/a.txt',
      name: 'a.txt',
      mime: 'text/plain',
      size: 10,
      conv: 'c1',
    );
    await waitForLog();
    expect(fileLogs(), isEmpty);
  });
}

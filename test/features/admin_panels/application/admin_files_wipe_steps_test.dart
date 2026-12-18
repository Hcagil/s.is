import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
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

final calls = <String>[];

class _ErrA implements Exception {}

class _ErrB implements Exception {}

class _ErrC implements Exception {}

class _StepTransfer extends FakeAdminFileTransfer {
  bool failDelete = false;
  bool failWipe = false;

  @override
  Future<void> deleteFile(String path) async {
    calls.add('deleteFile');
    deletedFiles.add(path);
    if (failDelete) throw _ErrA();
  }

  @override
  Future<void> wipe() async {
    calls.add('wipe');
    wipes += 1;
    if (failWipe) throw _ErrB();
  }
}

class _StepStore implements AdminFileStore {
  bool failClear = false;
  int clears = 0;
  List<AdminFileEntry> saved = [];

  @override
  Future<List<AdminFileEntry>> load() async => List.of(saved);

  @override
  Future<void> save(List<AdminFileEntry> es) async => saved = List.of(es);

  @override
  Future<void> clear() async {
    calls.add('clear');
    clears += 1;
    if (failClear) throw _ErrC();
    saved = [];
  }
}

void main() {
  late FakeAdminRepository repo;
  late _StepTransfer transfer;
  late _StepStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;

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

  Future<Object?> wipeErr() async {
    try {
      await ctrl.wipe();
    } catch (e) {
      return e;
    }
    return null;
  }

  Future<void> ingestTwo() async {
    transfer.receiveResult = const Ok('/tmp/in/a.bin');
    await ctrl.ingest([fileItem('f1')], bridgeUid: bridge);
    transfer.receiveResult = const Ok('/tmp/in/b.bin');
    await ctrl.ingest([fileItem('f2')], bridgeUid: bridge);
    await settle();
  }

  setUp(() {
    repo = FakeAdminRepository();
    transfer = _StepTransfer();
    store = _StepStore();
    calls.clear();
  });

  test(
    'K1 transfer wipe throws: store still cleared, state empty, error rethrown',
    () async {
      transfer.failWipe = true;
      start();
      await ingestTwo();
      final err = await wipeErr();
      expect(err, isA<_ErrB>(), reason: 'first error must reach the caller');
      expect(store.clears, 1, reason: 'store.clear must still run');
      expect(transfer.deletedFiles.length, 2);
      expect(c.read(adminFilesProvider), isEmpty);
    },
  );

  test(
    'K2 store clear throws: files and folder still wiped, error rethrown',
    () async {
      store.failClear = true;
      start();
      await ingestTwo();
      final err = await wipeErr();
      expect(err, isA<_ErrC>());
      expect(transfer.deletedFiles.length, 2);
      expect(transfer.wipes, 1);
      expect(c.read(adminFilesProvider), isEmpty);
    },
  );

  test('K3 every step throws: the earliest failing step is rethrown', () async {
    transfer.failDelete = true;
    transfer.failWipe = true;
    store.failClear = true;
    start();
    await ingestTwo();
    final err = await wipeErr();
    final firstIdx = calls.indexWhere(
      (s) => s == 'deleteFile' || s == 'wipe' || s == 'clear',
    );
    final expectedType = calls[firstIdx] == 'deleteFile'
        ? _ErrA
        : calls[firstIdx] == 'wipe'
        ? _ErrB
        : _ErrC;
    expect(
      err.runtimeType,
      expectedType,
      reason: 'the first error, not a later one',
    );
    expect(calls, containsAll(['deleteFile', 'wipe', 'clear']));
    expect(transfer.deletedFiles.length, 2);
  });

  test('K4 control: nothing throws, wipe completes', () async {
    start();
    await ingestTwo();
    final err = await wipeErr();
    expect(err, isNull);
    expect(transfer.wipes, 1);
    expect(store.clears, 1);
    expect(transfer.deletedFiles.length, 2);
  });
}

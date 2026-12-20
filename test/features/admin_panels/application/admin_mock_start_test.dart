import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';

class _Store implements AdminFileStore {
  _Store(this.items);
  List<AdminFileEntry> items;
  DateTime? loadedAt;
  @override
  Future<List<AdminFileEntry>> load() async {
    loadedAt = DateTime.now();
    return List.of(items);
  }

  @override
  Future<void> save(List<AdminFileEntry> e) async => items = List.of(e);

  @override
  Future<void> clear() async => items = [];
}

void main() {
  final sweeps = <({Set<String> tracked, DateTime before})>[];
  late FakeAdminFileTransfer transfer;
  setUp(() {
    sweeps.clear();
    transfer = FakeAdminFileTransfer();
  });

  ProviderContainer make(_Store store) {
    final c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(FakeAdminRepository()),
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
        mockSweepProvider.overrideWithValue((tracked, before) async {
          sweeps.add((tracked: tracked, before: before));
        }),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminFilesProvider, (_, _) {});
    return c;
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  final deltaPtr = AdminFilePointer.tryParse({
    ...testPointer(
      path: '$bridge/0123456789abcdef0123456789abcdef',
      name: 'mock.zip',
      mime: 'application/zip',
      conv: 'c1',
    ).toJson(),
    'view': 'preview',
    'mock': 12,
    'mockName': 'Login screen',
    'version': 2,
    'base': 'a' * 64,
  }, AdminFileDir.down)!;

  AdminFileEntry ready() => AdminFileEntry(
    id: 'f1',
    dir: AdminFileDir.down,
    name: 'mock.zip',
    size: 100,
    state: AdminFileState.ready,
    at: testNowSeconds,
    conv: 'c1',
    localPath: '/tmp/in/a.zip',
    preview: true,
    mock: 12,
    mockName: 'Login screen',
  );

  AdminFileEntry pending() => AdminFileEntry(
    id: 'f2',
    dir: AdminFileDir.down,
    name: 'mock.zip',
    size: 100,
    state: AdminFileState.receiving,
    at: testNowSeconds,
    conv: 'c1',
    pointer: deltaPtr,
    progress: 1,
    preview: true,
    mock: 12,
    mockName: 'Login screen',
  );

  test('a saved delta entry is dropped at start and not downloaded', () async {
    expect(deltaPtr.base, 'a' * 64);
    final store = _Store([ready(), pending()]);
    final c = make(store);
    await settle();
    expect(c.read(adminFilesProvider).map((e) => e.id).toList(), ['f1']);
    expect(transfer.receives, isEmpty);
    expect(store.items.any((e) => e.id == 'f2'), isFalse);
  });

  test('the inbox sweep runs once with the tracked paths and the time before loading', () async {
    final store = _Store([ready()]);
    final c = make(store);
    await settle();
    expect(sweeps.length, 1);
    expect(sweeps.single.tracked, {'/tmp/in/a.zip'});
    expect(
      sweeps.single.before,
      DateTime.fromMillisecondsSinceEpoch(testNowSeconds * 1000, isUtc: true),
    );
    expect(store.loadedAt, isNotNull);
    c.read(adminFilesProvider);
    await settle();
    expect(sweeps.length, 1);
  });
}

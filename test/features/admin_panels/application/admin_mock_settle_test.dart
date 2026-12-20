import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/domain/mock_update.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';
const hex = '0123456789abcdef0123456789abcdef';
const hex2 = 'fedcba9876543210fedcba9876543210';
const hex3 = '33333333333333333333333333333333';
const hex4 = '44444444444444444444444444444444';

class _Updater implements MockUpdater {
  final Map<String, bool> full = {};
  final merges = <({String current, String delta})>[];
  final holds = <Completer<String?>>[];
  String? merged;
  @override
  Future<bool> checkFull(String zipPath) async => full[zipPath] ?? true;
  @override
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  }) async {
    merges.add((current: currentZip, delta: deltaZip));
    if (holds.isNotEmpty) return holds.removeAt(0).future;
    return merged;
  }
}

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late MemoryAdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;
  late _Updater updater;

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

  AdminItem m(String id, int n, String h, {int? version, String? base}) =>
      AdminItem(
        id: id,
        kind: 'file',
        seq: 1,
        removed: false,
        fields: {
          ...testPointer(
            path: '$bridge/$h',
            name: 'mock.zip',
            mime: 'application/zip',
            conv: 'c1',
          ).toJson(),
          'view': 'preview',
          'mock': n,
          'mockName': 'Login screen',
          'version': version,
          'base': base,
          'kind': 'file',
          'v': 1,
        },
      );

  Future<void> put(AdminItem item, String path) async {
    transfer.receiveResult = Ok(path);
    await ctrl.ingest([item], bridgeUid: bridge);
    await pump();
    await pump();
  }

  List<String> ids(int n) =>
      entries().where((e) => e.mock == n).map((e) => e.id).toList();

  final b64 = 'a' * 64;

  setUp(() {
    repo = FakeAdminRepository();
    transfer = FakeAdminFileTransfer();
    store = MemoryAdminFileStore();
    updater = _Updater();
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
        mockUpdaterProvider.overrideWithValue(updater),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    c.listen(adminFilesProvider, (_, _) {});
    c.listen(adminMockUpdateProvider, (_, _) {});
    ctrl = c.read(adminFilesProvider.notifier);
  });

  test('1 a versioned full push at or below the remembered version is ignored silently', () async {
    await seedBridge();
    await put(m('f1', 12, hex, version: 2), '/tmp/in/a.zip');
    await put(m('f2', 12, hex2, version: 2), '/tmp/in/b.zip');
    await put(m('f3', 12, hex3, version: 1), '/tmp/in/c.zip');
    expect(ids(12), ['f1']);
    expect(c.read(adminMockUpdateProvider), isNull);
    expect(entries().single.localPath, '/tmp/in/a.zip');
  });

  test('2 an unversioned full push replaces', () async {
    await seedBridge();
    await put(m('f1', 12, hex, version: 2), '/tmp/in/a.zip');
    await put(m('f2', 12, hex2), '/tmp/in/b.zip');
    expect(ids(12), ['f2']);
    expect(transfer.deletedFiles, contains('/tmp/in/a.zip'));
  });

  test('3 a merged zip that fails the full check is dropped and the old version stays', () async {
    await seedBridge();
    await put(m('f1', 12, hex, version: 1), '/tmp/in/a.zip');
    updater.merged = '/tmp/in/m.zip';
    updater.full['/tmp/in/m.zip'] = false;
    await put(m('f2', 12, hex2, version: 2, base: b64), '/tmp/in/b.zip');
    expect(ids(12), ['f1']);
    final f1 = entries().single;
    expect(f1.state, AdminFileState.ready);
    expect(f1.localPath, '/tmp/in/a.zip');
    expect(f1.opensPreview, isTrue);
    final event = c.read(adminMockUpdateProvider);
    expect(event!.kind, MockUpdateKind.failed);
    expect(event.mock, 12);
    expect(
      transfer.deletedFiles,
      containsAll(['/tmp/in/m.zip', '/tmp/in/b.zip']),
    );
    expect(transfer.deletedFiles, isNot(contains('/tmp/in/a.zip')));
  });

  test('4 a merged zip that passes becomes the ready mock', () async {
    await seedBridge();
    await put(m('f1', 12, hex, version: 1), '/tmp/in/a.zip');
    updater.merged = '/tmp/in/m.zip';
    await put(m('f2', 12, hex2, version: 2, base: b64), '/tmp/in/b.zip');
    expect(ids(12), ['f2']);
    final f2 = entries().single;
    expect(f2.state, AdminFileState.ready);
    expect(f2.localPath, '/tmp/in/m.zip');
    final event = c.read(adminMockUpdateProvider);
    expect(event!.kind, MockUpdateKind.updated);
    expect(event.entryId, 'f2');
    expect(
      transfer.deletedFiles,
      containsAll(['/tmp/in/b.zip', '/tmp/in/a.zip']),
    );
  });

  test(
    '5 while a delta merges the entry is receiving without a local path',
    () async {
      await seedBridge();
      await put(m('f1', 12, hex, version: 1), '/tmp/in/a.zip');
      final hold = Completer<String?>();
      updater.holds.add(hold);
      transfer.receiveResult = const Ok('/tmp/in/b.zip');
      final done = ctrl.ingest([
        m('f2', 12, hex2, version: 2, base: b64),
      ], bridgeUid: bridge);
      await pump();
      await pump();
      final f2 = entries().firstWhere((e) => e.id == 'f2');
      expect(f2.state, AdminFileState.receiving);
      expect(f2.localPath, isNull);
      expect(f2.opensPreview, isFalse);
      hold.complete('/tmp/in/m.zip');
      await done;
      await pump();
      await pump();
      expect(
        entries().firstWhere((e) => e.id == 'f2').localPath,
        '/tmp/in/m.zip',
      );
    },
  );

  test(
    '6 a second delta of the same mock waits and merges onto the merged zip',
    () async {
      await seedBridge();
      await put(m('f1', 12, hex, version: 1), '/tmp/in/a.zip');
      final h1 = Completer<String?>();
      final h2 = Completer<String?>();
      updater.holds.addAll([h1, h2]);
      transfer.receiveResult = const Ok('/tmp/in/b.zip');
      final d1 = ctrl.ingest([
        m('f2', 12, hex2, version: 2, base: b64),
      ], bridgeUid: bridge);
      await pump();
      await pump();
      transfer.receiveResult = const Ok('/tmp/in/c.zip');
      final d2 = ctrl.ingest([
        m('f3', 12, hex3, version: 3, base: b64),
      ], bridgeUid: bridge);
      await pump();
      await pump();
      expect(updater.merges.length, 1);
      h1.complete('/tmp/in/m.zip');
      await d1;
      for (var i = 0; i < 50; i++) {
        await pump();
      }
      expect(updater.merges.length, 2);
      expect(updater.merges[1].current, '/tmp/in/m.zip');
      expect(updater.merges[1].delta, '/tmp/in/c.zip');
      h2.complete('/tmp/in/m2.zip');
      await d2;
      await pump();
      await pump();
      expect(ids(12), ['f3']);
      expect(entries().single.localPath, '/tmp/in/m2.zip');
    },
  );

  test('7 different mock numbers merge independently', () async {
    await seedBridge();
    await put(m('f1', 12, hex, version: 1), '/tmp/in/a.zip');
    await put(m('g1', 13, hex3, version: 1), '/tmp/in/g.zip');
    final h1 = Completer<String?>();
    updater.holds.add(h1);
    transfer.receiveResult = const Ok('/tmp/in/b.zip');
    final d1 = ctrl.ingest([
      m('f2', 12, hex2, version: 2, base: b64),
    ], bridgeUid: bridge);
    await pump();
    await pump();
    updater.merged = '/tmp/in/g2m.zip';
    await put(m('g2', 13, hex4, version: 2, base: b64), '/tmp/in/g2.zip');
    expect(ids(13), ['g2']);
    expect(
      entries().firstWhere((e) => e.id == 'g2').localPath,
      '/tmp/in/g2m.zip',
    );
    h1.complete('/tmp/in/m.zip');
    await d1;
  });
}

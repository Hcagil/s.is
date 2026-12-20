import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/mock_update.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';
const hexA = '0123456789abcdef0123456789abcdef';
const hexB = 'fedcba9876543210fedcba9876543210';
const hexC = '33333333333333333333333333333333';

/// Per-object download control: each pointer path can be held and finished
/// later, in any order, like real downloads that end out of order.
class _OrderedTransfer extends FakeAdminFileTransfer {
  final Map<String, Completer<Result<String>>> holds = {};
  final Map<String, Result<String>> results = {};

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    receives.add((p: p, bridgeUid: bridgeUid));
    final hold = holds[p.path];
    if (hold != null) return hold.future;
    return results[p.path] ?? const Err(NetworkFailure('x'));
  }
}

class _Updater implements MockUpdater {
  @override
  Future<bool> checkFull(String zipPath) async => true;
  @override
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  }) async => null;
}

void main() {
  late FakeAdminRepository repo;
  late _OrderedTransfer transfer;
  late MemoryAdminFileStore store;
  late ProviderContainer c;
  var now = testNowSeconds;

  List<AdminFileEntry> entries() => c.read(adminFilesProvider);
  Future<void> pump() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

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

  void start() {
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(now * 1000, isUtc: true),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(store),
        mockUpdaterProvider.overrideWithValue(_Updater()),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    c.listen(adminFilesProvider, (_, _) {});
    c.listen(adminMockUpdateProvider, (_, _) {});
  }

  // Stored mock-12 entry: arrival order is `at`.
  AdminFileEntry stored(
    String id,
    String h,
    int at,
    AdminFileState state, {
    String? localPath,
    int? seq,
  }) => AdminFileEntry(
    id: id,
    dir: AdminFileDir.down,
    name: 'mock.zip',
    size: 100,
    state: state,
    at: at,
    localPath: localPath,
    preview: true,
    mock: 12,
    mockName: 'Login screen',
    pointer: testPointer(
      path: '$bridge/$h',
      name: 'mock.zip',
      mime: 'application/zip',
    ),
    seq: seq,
  );

  List<String> ids() =>
      entries().where((e) => e.mock == 12).map((e) => e.id).toList();

  setUp(() {
    now = testNowSeconds;
    repo = FakeAdminRepository();
    transfer = _OrderedTransfer();
    store = MemoryAdminFileStore();
  });

  test('S1a seq survives a store round trip', () async {
    final e = stored('fY', hexB, 5, AdminFileState.ready, seq: 7);
    expect(AdminFileEntry.fromJson(e.toJson())!.seq, 7);
    final n = stored('fZ', hexC, 5, AdminFileState.ready);
    expect(AdminFileEntry.fromJson(n.toJson())!.seq, isNull);
  });

  test('S1b restart: older failed seq dropped', () async {
    await store.save([
      stored('fA', hexA, now - 100, AdminFileState.failed, seq: 10),
      stored(
        'fB',
        hexB,
        now,
        AdminFileState.ready,
        localPath: '/tmp/in/b.zip',
        seq: 11,
      ),
    ]);
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    start();
    await seedBridge();
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isEmpty,
    );
    expect(ids(), ['fB']);
    expect(entries().single.localPath, '/tmp/in/b.zip');
  });

  test('S2a equal seq: older failed dropped', () async {
    await store.save([
      stored('fA', hexA, now - 100, AdminFileState.failed, seq: 10),
      stored(
        'fB',
        hexB,
        now,
        AdminFileState.ready,
        localPath: '/tmp/in/b.zip',
        seq: 10,
      ),
    ]);
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    start();
    await seedBridge();
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isEmpty,
    );
    expect(ids(), ['fB']);
  });

  test('S2b equal seq: newer failed downloaded', () async {
    await store.save([
      stored('fA', hexA, now, AdminFileState.failed, seq: 10),
      stored(
        'fB',
        hexB,
        now - 100,
        AdminFileState.ready,
        localPath: '/tmp/in/b.zip',
        seq: 10,
      ),
    ]);
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    start();
    await seedBridge();
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isNotEmpty,
    );
    expect(ids(), ['fA']);
  });

  test('S3a seq null older dropped', () async {
    await store.save([
      stored('fA', hexA, now - 100, AdminFileState.failed, seq: null),
      stored(
        'fB',
        hexB,
        now,
        AdminFileState.ready,
        localPath: '/tmp/in/b.zip',
        seq: 11,
      ),
    ]);
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    start();
    await seedBridge();
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isEmpty,
    );
    expect(ids(), ['fB']);
  });

  test('S3b seq null newer dropped', () async {
    await store.save([
      stored('fA', hexA, now - 100, AdminFileState.failed, seq: 11),
      stored(
        'fB',
        hexB,
        now,
        AdminFileState.ready,
        localPath: '/tmp/in/b.zip',
        seq: null,
      ),
    ]);
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    start();
    await seedBridge();
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isEmpty,
    );
    expect(ids(), ['fB']);
  });

  test('S3c seq null newer by at downloaded', () async {
    await store.save([
      stored('fA', hexA, now, AdminFileState.failed, seq: null),
      stored(
        'fB',
        hexB,
        now - 100,
        AdminFileState.ready,
        localPath: '/tmp/in/b.zip',
        seq: 11,
      ),
    ]);
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    start();
    await seedBridge();
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isNotEmpty,
    );
    expect(ids(), ['fA']);
  });
}

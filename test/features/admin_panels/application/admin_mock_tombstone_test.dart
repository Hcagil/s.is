import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_mock_update.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/mock_update.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';
const hexA = '0123456789abcdef0123456789abcdef';
const hexB = 'fedcba9876543210fedcba9876543210';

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
  late AdminFilesController ctrl;
  var now = testNowSeconds;
  var step = 10;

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
    ctrl = c.read(adminFilesProvider.notifier);
  }

  AdminItem push(String id, String h, {int seq = 1}) => AdminItem(
    id: id,
    kind: 'file',
    seq: seq,
    removed: false,
    fields: {
      ...testPointer(
        path: '$bridge/$h',
        name: 'mock.zip',
        mime: 'application/zip',
        conv: 'c1',
        exp: now + 86400,
      ).toJson(),
      'view': 'preview',
      'mock': 12,
      'mockName': 'Login screen',
      'kind': 'file',
      'v': 1,
    },
  );

  List<String> ids() =>
      entries().where((e) => e.mock == 12).map((e) => e.id).toList();

  Future<void> arrive(AdminItem item) async {
    now += step;
    await ctrl.ingest([item], bridgeUid: bridge);
  }

  setUp(() {
    now = testNowSeconds;
    step = 10;
    repo = FakeAdminRepository();
    transfer = _OrderedTransfer();
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    transfer.results['$bridge/$hexB'] = const Ok('/tmp/in/b.zip');
    store = MemoryAdminFileStore();
  });

  test('U1a a tombstone older than 7 days is dropped at load and its id is accepted again', () async {
    const delta = 604800 + 100;
    start();
    await seedBridge();
    await pump();
    await arrive(push('fA', hexA, seq: 10));
    await pump();
    await arrive(push('fB', hexB, seq: 11));
    await pump();
    expect(ids(), ['fB']);
    c.dispose();
    now += delta;
    start();
    await seedBridge();
    await pump();
    transfer.receives.clear();
    await arrive(push('fA', hexA, seq: 12));
    await pump();
    final receives = transfer.receives
        .where((r) => r.p.path == '$bridge/$hexA')
        .toList();
    expect(receives.length, 1);
  });

  test('U1b a tombstone just inside 7 days still blocks the id', () async {
    const delta = 604800 - 1000;
    start();
    await seedBridge();
    await pump();
    await arrive(push('fA', hexA, seq: 10));
    await pump();
    await arrive(push('fB', hexB, seq: 11));
    await pump();
    expect(ids(), ['fB']);
    c.dispose();
    now += delta;
    start();
    await seedBridge();
    await pump();
    transfer.receives.clear();
    await arrive(push('fA', hexA, seq: 12));
    await pump();
    final receives = transfer.receives
        .where((r) => r.p.path == '$bridge/$hexA')
        .toList();
    expect(receives.isEmpty, true);
  });

  test('U2 wipe clears tombstones', () async {
    start();
    await seedBridge();
    await arrive(push('fA', hexA, seq: 10));
    await pump();
    await arrive(push('fB', hexB, seq: 11));
    await pump();
    expect(ids(), ['fB']);
    await ctrl.wipe();
    await pump();
    transfer.receives.clear();
    await arrive(push('fA', hexA, seq: 10));
    await pump();
    final hexAReceives = transfer.receives
        .where((r) => r.p.path == '$bridge/$hexA')
        .toList();
    expect(hexAReceives.length, 1);
  });

  test('U3 tombstones never appear in the provider', () async {
    start();
    await seedBridge();
    await arrive(push('fA', hexA, seq: 10));
    await pump();
    await arrive(push('fB', hexB, seq: 11));
    await pump();
    expect(entries().any((e) => e.state == AdminFileState.replaced), isFalse);
    expect(entries().any((e) => e.id == 'fA'), isFalse);

    // Restart
    c.dispose();
    start();
    await seedBridge();
    await pump();
    expect(entries().any((e) => e.state == AdminFileState.replaced), isFalse);
    expect(entries().any((e) => e.id == 'fA'), isFalse);
  });
}

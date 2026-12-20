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

  // An unversioned full push of mock 12 (no `version` field at all).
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
      ).toJson(),
      'view': 'preview',
      'mock': 12,
      'mockName': 'Login screen',
      'kind': 'file',
      'v': 1,
    },
  );

  // Stored mock-12 entry: arrival order is `at`.
  AdminFileEntry stored(
    String id,
    String h,
    int at,
    AdminFileState state, {
    String? localPath,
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
  );

  List<String> ids() =>
      entries().where((e) => e.mock == 12).map((e) => e.id).toList();

  // Arrival order: each push gets a later `at` than the one before.
  Future<void> arrive(AdminItem item) async {
    now += step;
    await ctrl.ingest([item], bridgeUid: bridge);
  }

  setUp(() {
    now = testNowSeconds;
    step = 10;
    repo = FakeAdminRepository();
    transfer = _OrderedTransfer();
    store = MemoryAdminFileStore();
  });

  test(
    'O1 an older push that finishes last never replaces the newer',
    () async {
      start();
      await seedBridge();
      transfer.holds['$bridge/$hexA'] = Completer<Result<String>>();
      transfer.results['$bridge/$hexB'] = const Ok('/tmp/in/b.zip');

      // The newer push (seq 11) is seen first and is ready at once; the older
      // one (seq 10, sent first) is seen later and finishes after it.
      await arrive(push('fB', hexB, seq: 11));
      await pump();
      expect(ids(), ['fB']);
      final older = arrive(push('fA', hexA, seq: 10));
      await pump();
      transfer.holds['$bridge/$hexA']!.complete(const Ok('/tmp/in/a.zip'));
      await older;
      await pump();

      expect(ids(), ['fB']);
      final cur = entries().firstWhere((e) => e.id == 'fB');
      expect(cur.state, AdminFileState.ready);
      expect(cur.localPath, '/tmp/in/b.zip');
    },
  );

  test('O2 start-up resume drops an entry older than the ready mock', () async {
    await store.save([
      stored('fA', hexA, now - 100, AdminFileState.failed),
      stored('fB', hexB, now, AdminFileState.ready, localPath: '/tmp/in/b.zip'),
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

  test('O3 retry of an older entry does not replace the newer one', () async {
    start();
    await seedBridge();
    transfer.results['$bridge/$hexB'] = const Ok('/tmp/in/b.zip');
    // Newer push is ready; the older one (seq 10) is seen later and its
    // first download fails, so it may stay as a failed entry.
    await arrive(push('fB', hexB, seq: 11));
    await pump();
    await arrive(push('fA', hexA, seq: 10));
    await pump();
    transfer.receives.clear();
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');

    await ctrl.retry('fA');
    await pump();

    expect(
      transfer.receives.where((r) => r.p.path == '$bridge/$hexA'),
      isEmpty,
    );
    final cur = entries().where((e) => e.id == 'fB').single;
    expect(cur.state, AdminFileState.ready);
    expect(cur.localPath, '/tmp/in/b.zip');
    expect(
      entries().any((e) => e.id == 'fA' && e.state == AdminFileState.ready),
      isFalse,
    );
  });

  test('O4 settling an older mock never deletes a newer entry', () async {
    start();
    await seedBridge();
    transfer.holds['$bridge/$hexA'] = Completer<Result<String>>();
    transfer.results['$bridge/$hexC'] = const Ok('/tmp/in/c.zip');

    await arrive(push('fC', hexC, seq: 12)); // newest, ready
    await pump();
    final older = arrive(push('fA', hexA, seq: 10));
    await pump();
    transfer.holds['$bridge/$hexA']!.complete(const Ok('/tmp/in/a.zip'));
    await older;
    await pump();

    expect(ids(), contains('fC'));
    expect(transfer.deletedFiles, isNot(contains('/tmp/in/c.zip')));
    expect(transfer.deletedObjects, isNot(contains('$bridge/$hexC')));
  });

  test('O5 a newer push still replaces an older ready one', () async {
    start();
    await seedBridge();
    transfer.results['$bridge/$hexA'] = const Ok('/tmp/in/a.zip');
    transfer.results['$bridge/$hexB'] = const Ok('/tmp/in/b.zip');
    await arrive(push('fA', hexA));
    await pump();
    await arrive(push('fB', hexB));
    await pump();

    expect(ids(), ['fB']);
    expect(entries().single.localPath, '/tmp/in/b.zip');
    expect(transfer.deletedFiles, contains('/tmp/in/a.zip'));
  });
}

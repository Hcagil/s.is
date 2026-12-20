import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'admin_fakes.dart';
import 'admin_file_fakes.dart';

const bridge = '11111111-2222-4333-8444-555555555555';
const hex = '0123456789abcdef0123456789abcdef';

AdminItem fileItem(
  String id,
  AdminFilePointer p, {
  bool removed = false,
  String kind = 'file',
  int v = 1,
}) => AdminItem(
  id: id,
  kind: kind,
  seq: 1,
  removed: removed,
  fields: {...p.toJson(), 'kind': 'file', 'v': v},
);

void main() {
  late FakeAdminRepository repo;
  late FakeAdminFileTransfer transfer;
  late MemoryAdminFileStore store;
  late ProviderContainer c;
  late AdminFilesController ctrl;

  List<AdminFileEntry> entries() => c.read(adminFilesProvider);

  // The download takes the bridge uid from the open snapshot's dashboard.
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

  // Builds the container; call after the test has set up repo/store.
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

  setUp(() {
    repo = FakeAdminRepository();
    transfer = FakeAdminFileTransfer();
    store = MemoryAdminFileStore();
  });

  // --------------------------------------------------------------------------
  // W1: resume waits
  test('W1 resume waits', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    await store.save([entry]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      fa.elapse(const Duration(seconds: 5));
      expect(transfer.receives, isEmpty);

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives.length, 1);
      expect(transfer.receives.single.bridgeUid, bridge);
    });
  });

  // --------------------------------------------------------------------------
  // W2: timeout
  test('W2 timeout', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    await store.save([entry]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      fa.elapse(const Duration(seconds: 19));
      expect(transfer.receives, isEmpty);
      expect(entries().single.state, isNot(AdminFileState.failed));

      fa.elapse(const Duration(seconds: 2));
      expect(transfer.receives, isEmpty);
      expect(entries().single.state, AdminFileState.failed);
    });
  });

  // --------------------------------------------------------------------------
  // W3: late uid
  test('W3 late uid', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    await store.save([entry]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      fa.elapse(const Duration(seconds: 21));
      expect(entries().single.state, AdminFileState.failed);

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives.length, 1);
      expect(transfer.receives.single.bridgeUid, bridge);

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives.length, 1);
    });
  });

  // --------------------------------------------------------------------------
  // W4: wipe after timeout
  test('W4 wipe after timeout', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    await store.save([entry]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      fa.elapse(const Duration(seconds: 21));
      expect(entries().single.state, AdminFileState.failed);

      unawaited(ctrl.wipe());
      fa.flushMicrotasks();

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives, isEmpty);
      expect(entries(), isEmpty);
    });
  });

  // --------------------------------------------------------------------------
  // W5: two files
  test('W5 two files', () async {
    final entryA = AdminFileEntry(
      id: 'a',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    final entryB = AdminFileEntry(
      id: 'b',
      dir: AdminFileDir.down,
      name: 'b.txt',
      size: 200,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(path: '$bridge/fedcba9876543210fedcba9876543210'),
    );
    await store.save([entryA, entryB]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      fa.elapse(const Duration(seconds: 21));
      expect(entries().length, 2);
      expect(entries().every((e) => e.state == AdminFileState.failed), isTrue);
      expect(transfer.receives, isEmpty);

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives.length, 2);
    });
  });

  // R1: retry waits for the uid then downloads
  test('R1 retry waits for the uid then downloads', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.failed,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    await store.save([entry]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      unawaited(ctrl.retry('f1'));
      fa.flushMicrotasks();
      expect(entries().single.state, AdminFileState.receiving);

      fa.elapse(const Duration(seconds: 5));
      expect(transfer.receives, isEmpty);

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives.length, 1);
      expect(transfer.receives.single.bridgeUid, bridge);
    });
  });

  // R2: retry with no uid for 20 s ends failed without receive
  test('R2 retry with no uid for 20 s ends failed without receive', () async {
    final entry = AdminFileEntry(
      id: 'f1',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.failed,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    await store.save([entry]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      unawaited(ctrl.retry('f1'));
      fa.flushMicrotasks();
      expect(entries().single.state, AdminFileState.receiving);

      fa.elapse(const Duration(seconds: 19));
      expect(transfer.receives, isEmpty);
      expect(entries().single.state, AdminFileState.receiving);

      fa.elapse(const Duration(seconds: 2));
      expect(transfer.receives, isEmpty);
      expect(entries().single.state, AdminFileState.failed);
    });
  });

  // repro: retry after an earlier timeout must wait
  // R3: a second download while the listener exists waits too
  test('R3 a second download while the listener exists waits too', () async {
    final entryA = AdminFileEntry(
      id: 'a',
      dir: AdminFileDir.down,
      name: 'a.txt',
      size: 100,
      state: AdminFileState.receiving,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(),
    );
    final entryB = AdminFileEntry(
      id: 'b',
      dir: AdminFileDir.down,
      name: 'b.txt',
      size: 200,
      state: AdminFileState.failed,
      at: testNowSeconds,
      localPath: null,
      pointer: testPointer(path: '$bridge/fedcba9876543210fedcba9876543210'),
    );
    await store.save([entryA, entryB]);

    fakeAsync((fa) {
      start();
      fa.flushMicrotasks();

      fa.elapse(const Duration(seconds: 21));
      expect(entries().length, 2);
      expect(entries().every((e) => e.state == AdminFileState.failed), isTrue);
      expect(transfer.receives, isEmpty);

      unawaited(ctrl.retry('b'));
      fa.flushMicrotasks();
      fa.elapse(const Duration(seconds: 1));
      expect(
        entries().firstWhere((e) => e.id == 'b').state,
        AdminFileState.receiving,
      );
      expect(transfer.receives, isEmpty);

      unawaited(seedBridge());
      fa.flushMicrotasks();

      expect(transfer.receives.length, greaterThanOrEqualTo(1));
      expect(transfer.receives.every((r) => r.bridgeUid == bridge), isTrue);
    });
  });
}

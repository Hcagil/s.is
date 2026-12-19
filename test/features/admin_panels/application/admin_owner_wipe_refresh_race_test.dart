// test/features/admin_panels/application/admin_owner_wipe_refresh_race_test.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import './admin_fakes.dart';
import './admin_file_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

const bridge = '11111111-2222-4333-8444-555555555555';
final dashboardItem = AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
);
AdminItem fileItem(String id) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {...testPointer().toJson(), 'kind': 'file', 'v': 1},
);

/// Session controller used in tests.
/// Keeps a static initial value that can be set before each test.
class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  /// Emit a new session state.
  void emit(SessionState s) => state = AsyncData(s);
}

/// Repository that can hold a fetch until a completer is completed.
class HeldRepo extends FakeAdminRepository {
  Completer<void>? hold;

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    if (hold == null) return super.fetch(afterId);
    fetchCalls.add(afterId);
    final rows = fetchQueue.isNotEmpty ? fetchQueue.removeAt(0) : <AdminRow>[];
    await hold!.future;
    return Ok(rows);
  }
}

class World {
  World(
    this.c,
    this.ctrl,
    this.repo,
    this.unlock,
    this.snap,
    this.transfer,
    this.store,
    this.opening,
  );
  final ProviderContainer c;
  final AdminPanelsController ctrl;
  final HeldRepo repo;
  final FakeAdminUnlock unlock;
  final FakeAdminSnapshotStore snap;
  final FakeAdminFileTransfer transfer;
  final MemoryAdminFileStore store;
  final Future<void> opening;
}

/// Helper that builds a ProviderContainer with the required overrides
/// and returns the container together with the fake objects used.
/// Accepts an optional [unlock] to replace the default FakeAdminUnlock.
Future<ProviderContainer> scope({
  required FakeAdminRepository repo,
  required FakeAdminSnapshotStore snap,
  required FakeAdminSeenStore seen,
  required FakeAdminFileTransfer transfer,
  required MemoryAdminFileStore store,
  FakeAdminUnlock? unlock,
}) async {
  _Session.initial = const Allowed(me);
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(unlock ?? FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(snap),
      adminSeenStoreProvider.overrideWithValue(seen),
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(store),
      adminClockProvider.overrideWithValue(
        () => DateTime.fromMillisecondsSinceEpoch(
          testNowSeconds * 1000,
          isUtc: true,
        ),
      ),
    ],
  );
  // Listen to the wipe provider to trigger it.
  c.listen(adminOwnerWipeProvider, (_, _) {});
  // Listen to panels to keep state alive
  c.listen(adminPanelsProvider, (_, _) {});
  // Listen to files to keep state alive
  c.listen(adminFilesProvider, (_, _) {});
  // Wait for the session controller to finish building.
  await c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  return c;
}

/// Common arrange step used by every test.
Future<World> arrange() async {
  final repo = HeldRepo();
  final unlock = FakeAdminUnlock();
  final snap = FakeAdminSnapshotStore();
  final seen = FakeAdminSeenStore();
  final transfer = FakeAdminFileTransfer();
  final store = MemoryAdminFileStore();

  final c = await scope(
    repo: repo,
    snap: snap,
    seen: seen,
    transfer: transfer,
    store: store,
    unlock: unlock,
  );

  final ctrl = c.read(adminPanelsProvider.notifier);

  // Initial snapshot
  repo.fetchQueue = [
    [
      snapRow(1, 1, items: [dashboardItem, qItem('Q-1')]),
    ],
  ];
  await ctrl.open('r');
  await pumpEventQueue();
  expect(c.read(adminPanelsProvider).hasSnapshot, isTrue);
  expect(snap.saved, isNotNull);

  // Lock panels
  ctrl.lock();
  await pumpEventQueue();

  // Prepare background fetch
  repo.hold = Completer<void>();
  repo.fetchQueue = [
    [
      AdminRow(
        id: 2,
        epoch: 1,
        seq: 2,
        message: AdminSnapshotPart(
          id: 's2',
          part: 1,
          parts: 1,
          cursor: 6,
          truncated: false,
          items: [dashboardItem, qItem('Q-1')],
          results: const [],
          files: [fileItem('f1')],
        ),
      ),
    ],
  ];
  transfer.receiveResult = const Ok('/tmp/in/x.bin');
  ctrl.startBackground();
  await pumpEventQueue();
  expect(repo.fetchCalls.length, 2);

  // Open panels again to trigger unlock
  unlock.hold = Completer<AdminUnlockResult>();
  final opening = ctrl.open('r');
  await pumpEventQueue();
  expect(unlock.calls, 2);

  return World(c, ctrl, repo, unlock, snap, transfer, store, opening);
}

void main() {
  group('owner wipe refresh race', () {
    test('control, must be GREEN: without a wipe the held refresh saves the snapshot', () async {
      final w = await arrange();
      final repo = w.repo;
      final unlock = w.unlock;

      // Complete fetch and unlock
      repo.hold!.complete();
      unlock.hold!.complete(AdminUnlockResult.ok);
      await w.opening;
      await pumpEventQueue();

      expect(
        w.snap.saveCalls,
        2,
        reason: 'the held refresh writes the snapshot back when nothing wipes',
      );
      expect(
        w.c.read(adminFilesProvider).map((e) => e.id),
        contains('f1'),
        reason: 'the held refresh ingests the file when nothing wipes',
      );
    });

    final states = [
      ('SignedOut', const SignedOut()),
      ('Denied', const Denied()),
      ('Replaced', const Replaced()),
    ];

    for (final (label, state) in states) {
      test(
        'owner wipe ($label) while the unlock prompt is open: the late unlock ok does not open the panels',
        () async {
          final w = await arrange();
          final c = w.c;
          final repo = w.repo;
          final unlock = w.unlock;
          final snap = w.snap;
          final transfer = w.transfer;
          final store = w.store;

          // Emit the wipe state while unlock is pending
          (c.read(sessionControllerProvider.notifier) as _Session).emit(state);

          await pumpEventQueue();
          expect(repo.forgetCalls, 1);
          expect(c.read(adminPanelsProvider).hasSnapshot, isFalse);
          expect(transfer.wipes, 1);

          final saves = snap.saveCalls;
          final fetches = repo.fetchCalls.length;
          final recvs = transfer.receives.length;

          // Complete fetch
          repo.hold!.complete();
          await pumpEventQueue();

          expect(c.read(adminPanelsProvider).hasSnapshot, isFalse);
          expect(
            snap.saveCalls,
            saves,
            reason: 'no snapshot save after the wipe cleared the store',
          );
          expect(snap.saved, isNull);
          expect(
            transfer.receives.length,
            recvs,
            reason: 'no file ingest after files.wipe()',
          );
          expect(c.read(adminFilesProvider), isEmpty);
          expect(await store.load(), isEmpty);

          // Complete unlock
          unlock.hold!.complete(AdminUnlockResult.ok);
          await w.opening;
          await pumpEventQueue();

          expect(c.read(adminPanelsProvider).hasSnapshot, isFalse);
          expect(c.read(adminPanelsProvider).snapshot.questions, isEmpty);
          expect(
            repo.fetchCalls.length,
            fetches,
            reason: 'poll must not fetch again',
          );
        },
      );
    }
  });
}

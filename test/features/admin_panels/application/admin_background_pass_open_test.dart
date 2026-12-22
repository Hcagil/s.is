// test/features/admin_panels/application/admin_background_pass_open_test.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';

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

/// Snapshot store that can hold a save until a completer is completed.
class HeldSnapStore extends FakeAdminSnapshotStore {
  Completer<void>? hold;
  int waiting = 0;

  @override
  Future<void> save(AdminSavedSnapshot saved) async {
    final h = hold;
    if (h != null) {
      waiting++;
      await h.future;
    }
    await super.save(saved);
  }
}

/// Number repo that can hold a saveLastDownSeq until a completer is completed.
class HeldNumberRepo extends HeldRepo {
  Completer<void>? numberHold;
  int numberWaiting = 0;

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) async {
    final h = numberHold;
    if (h != null) {
      numberWaiting++;
      await h.future;
    }
    await super.saveLastDownSeq(epoch, seq);
  }
}

class World2 {
  World2(this.c, this.ctrl, this.repo, this.unlock, this.snap);
  final ProviderContainer c;
  final AdminPanelsController ctrl;
  final HeldNumberRepo repo;
  final FakeAdminUnlock unlock;
  final HeldSnapStore snap;
}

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
  c.listen(adminOwnerWipeProvider, (_, _) {});
  c.listen(adminPanelsProvider, (_, _) {});
  c.listen(adminFilesProvider, (_, _) {});
  await c.read(sessionControllerProvider.future);
  await pumpEventQueue();
  return c;
}

Future<World2> arrange() async {
  final repo = HeldNumberRepo();
  final unlock = FakeAdminUnlock();
  final snap = HeldSnapStore();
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
          items: [dashboardItem, qItem('Q-1'), qItem('Q-2')],
          results: const [],
          files: [fileItem('f1')],
        ),
      ),
    ],
  ];
  transfer.receiveResult = const Ok('/tmp/in/x.bin');

  return World2(c, ctrl, repo, unlock, snap);
}

void arrived(World2 w, String why) {
  expect(
    w.c.read(adminPanelsProvider).snapshot.questions,
    hasLength(2),
    reason: why,
  );
  expect(
    w.c.read(adminFilesProvider).map((e) => e.id),
    contains('f1'),
    reason: why,
  );
}

void main() {
  group('background pass that waits while owner opens', () {
    for (final where in [
      'the fetch',
      'the save of the number',
      'the save of the snapshot',
    ]) {
      test(
        'a background pass that waits at $where while the owner opens the panels: the row and its file arrive',
        () async {
          final w = await arrange();
          final hold = Completer<void>();
          switch (where) {
            case 'the fetch':
              w.repo.hold = hold;
              break;
            case 'the save of the number':
              w.repo.numberHold = hold;
              break;
            default:
              w.snap.hold = hold;
          }

          w.ctrl.startBackground();
          await pumpEventQueue();

          // Verify waiting
          if (where == 'the fetch') {
            expect(w.repo.fetchCalls.length, 2);
          } else if (where == 'the save of the number') {
            expect(w.repo.numberWaiting, greaterThan(0));
          } else {
            expect(w.snap.waiting, greaterThan(0));
          }

          // Open panels
          w.unlock.hold = Completer<AdminUnlockResult>();
          final opening = w.ctrl.open('r');
          await pumpEventQueue();
          w.unlock.hold!.complete(AdminUnlockResult.ok);
          await pumpEventQueue();
          w.repo.hold = null;
          w.repo.numberHold = null;
          w.snap.hold = null;
          hold.complete();
          await opening;
          await pumpEventQueue();

          await w.ctrl.refresh();
          await pumpEventQueue();

          arrived(w, 'after the opening');
          expect(w.c.read(adminPanelsProvider).hasSnapshot, isTrue);
          expect(w.snap.saved, isNotNull);
        },
      );
    }

    test('a push that arrives just before the opening does not make the owner wait longer than one pass', () async {
      final w = await arrange();
      w.ctrl.startBackground();
      final before = w.repo.fetchCalls.length;
      await w.ctrl.open('r');
      await pumpEventQueue();
      arrived(w, 'right after the opening, without a further poll');
      expect(w.repo.fetchCalls.length, lessThanOrEqualTo(before + 2));
    });
  });
}

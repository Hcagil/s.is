// test/features/admin_panels/application/admin_wipe_during_send_test.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';

import '../../../support/spy_admin_draft_store.dart';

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

/// Repository that can hold a fetch until a completer is completed.
class GatedRepo extends FakeAdminRepository {
  Completer<void>? fetchGate;
  Completer<void>? sendGate;

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    if (fetchGate == null) return super.fetch(afterId);
    fetchCalls.add(afterId);
    final rows = fetchQueue.isNotEmpty ? fetchQueue.removeAt(0) : <AdminRow>[];
    await fetchGate!.future;
    return Ok(rows);
  }

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final r = await super.send(message);
    await sendGate?.future;
    return r;
  }
}

Future<
  (
    ProviderContainer,
    GatedRepo,
    FakeAdminSnapshotStore,
    FakeAdminFileTransfer,
    MemoryAdminFileStore,
  )
>
opened() async {
  final repo = GatedRepo();
  final snap = FakeAdminSnapshotStore();
  final transfer = FakeAdminFileTransfer();
  final store = MemoryAdminFileStore();

  final c = await scope(
    repo: repo,
    snap: snap,
    seen: FakeAdminSeenStore(),
    transfer: transfer,
    store: store,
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
  await ctrl.refresh();
  expect(c.read(adminPanelsProvider).hasSnapshot, isTrue);
  expect(snap.saved, isNotNull);

  return (c, repo, snap, transfer, store);
}

/// Session controller used in tests.
/// Keeps a static initial value that can be set before each test.
class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  /// Emit a new session state.
  void emit(SessionState s) => state = AsyncData(s);
}

/// Helper that builds a ProviderContainer with the required overrides
/// and returns the container together with the fake objects used.
/// Uses FakeAdminUnlock() by default.
Future<ProviderContainer> scope({
  required FakeAdminRepository repo,
  required FakeAdminSnapshotStore snap,
  required FakeAdminSeenStore seen,
  required FakeAdminFileTransfer transfer,
  required MemoryAdminFileStore store,
}) async {
  _Session.initial = const Allowed(me);
  final c = ProviderContainer.test(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      adminPanelsRepositoryProvider.overrideWithValue(repo),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(snap),
      adminSeenStoreProvider.overrideWithValue(seen),
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(store),
      adminDraftStoreProvider.overrideWithValue(SpyAdminDraftStore()),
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

void main() {
  group('admin wipe during send', () {
    test('N2: a fetch on its way does not save the snapshot again after a "not the owner" wipe', () async {
      final (c, repo, snap, _, _) = await opened();

      repo.fetchGate = Completer<void>();
      repo.fetchQueue = [
        [
          snapRow(
            2,
            2,
            snapId: 's2',
            cursor: 6,
            items: [dashboardItem, qItem('Q-2')],
          ),
        ],
      ];

      final running = c.read(adminPanelsProvider.notifier).refresh();
      await pumpEventQueue();

      repo.statusResult = const Ok(null);
      repo.sendResult = const Err(DeniedFailure());

      await c.read(adminPanelsProvider.notifier).answerQuestion('Q-1', 'a');
      await pumpEventQueue();

      expect(
        snap.saved,
        isNull,
        reason: 'setup: the refused send wiped the phone',
      );

      repo.fetchGate!.complete();
      await running;
      await pumpEventQueue();

      expect(snap.saved, isNull, reason: 'nothing comes back after the wipe');
    });

    test(
      'N5: a wipe while a file message is being sent keeps no copy of the file',
      () async {
        final (c, repo, _, transfer, store) = await opened();

        transfer.uploadResult = Ok(
          testPointer(
            dir: AdminFileDir.up,
            name: 'a.jpg',
            mime: 'image/jpeg',
            conv: 'c1',
          ),
        );

        repo.sendGate = Completer<void>();

        final sending = c
            .read(adminFilesProvider.notifier)
            .send(
              path: '/p/a.jpg',
              name: 'a.jpg',
              mime: 'image/jpeg',
              size: 100,
              conv: 'c1',
            );
        await pumpEventQueue();

        expect(
          repo.sent.where((m) => m['fileId'] != null),
          hasLength(1),
          reason: 'setup: the message is on its way',
        );

        final kept = transfer.kept.length;

        (c.read(sessionControllerProvider.notifier) as _Session).emit(
          const SignedOut(),
        );
        await pumpEventQueue();

        expect(transfer.wipes, 1, reason: 'setup: wiped');

        repo.sendGate!.complete();
        await sending;
        await pumpEventQueue();

        final lateCopies = transfer.kept.skip(kept).length;
        expect(c.read(adminFilesProvider), isEmpty);
        expect(await store.load(), isEmpty);
        expect(
          lateCopies == 0 || transfer.deletedFiles.length >= lateCopies,
          isTrue,
          reason: 'a copy made after the wipe must be deleted',
        );
      },
    );
  });
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import 'admin_fakes.dart';

void main() {
  late FakeAdminRepository repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late FakeAdminSeenStore seenStore;
  late ProviderContainer c;
  late AdminPanelsController ctrl;
  late DateTime now;

  AdminPanelsState st() => c.read(adminPanelsProvider);

  setUp(() {
    repo = FakeAdminRepository();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore();
    seenStore = FakeAdminSeenStore()
      ..saved = {
        'talk': <String>{},
        'questions': <String>{},
        'tasks': <String>{},
      };
    now = DateTime.utc(2026, 1, 1, 12);
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminSeenStoreProvider.overrideWithValue(seenStore),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  // Helper to create a conversation item
  AdminItem convItem(String id, {int seen = 0, int mat = 0}) => AdminItem(
    id: 'c:$id',
    kind: 'talk',
    seq: 1,
    removed: false,
    fields: {
      'id': id,
      'topic': 'T',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
      'seen': seen,
      'mat': mat,
    },
  );

  test(
    'a read mark left over from the old link is not sent on the new one',
    () {
      fakeAsync((async) {
        // 1) Initial fetch with one conversation
        repo.fetchQueue = [
          [
            snapRow(1, 1, cursor: 5, items: [convItem('c1', mat: 20)]),
          ],
        ];

        // Open controller and flush initial microtasks
        unawaited(ctrl.open('reason'));
        async.flushMicrotasks();
        ctrl.setForeground(true);
        async.flushMicrotasks();

        // 2) Simulate a failed send of a read mark
        repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('boom'));
        final conv = st().snapshot.conversations.first;
        unawaited(ctrl.markConversationRead(conv, 5));
        async.flushMicrotasks();

        // Verify that the mark was attempted once
        expect(repo.sent.length, 1, reason: 'setup: the mark was tried');

        // 3) New link: switch to epoch 2 and provide a new snapshot
        repo.statusResult = const Ok<AdminStatus?>(
          AdminStatus(AdminLinkPhase.linked, epoch: 2),
        );
        repo.sendEpoch = 2;
        repo.sendResult = null;
        repo.fetchQueue = [
          [
            snapRow(
              50,
              1,
              epoch: 2,
              snapId: 'new',
              cursor: 3,
              items: [convItem('c1', mat: 20)],
            ),
          ],
        ];
        repo.sent.clear();
        unawaited(ctrl.refresh());
        async.flushMicrotasks();

        // 4) Advance time 10 times to trigger polling
        for (var i = 0; i < 10; i++) {
          now = now.add(const Duration(seconds: 6));
          async.elapse(const Duration(seconds: 6));
          async.flushMicrotasks();
        }

        // 5) Assertions
        expect(
          repo.fetchQueue,
          isEmpty,
          reason: 'setup: the new list was read',
        );
        expect(
          repo.sent.where((m) => m['kind'] == 'read'),
          isEmpty,
          reason: 'the old read mark must not go to the new link',
        );
      });
    },
  );
}

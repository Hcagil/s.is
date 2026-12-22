import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_two_road_rig.dart';
import 'admin_fakes.dart';

class HeldSendRepo extends FakeAdminRepository {
  Completer<void>? hold;
  int waiting = 0;

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final h = hold;
    if (h != null && message['kind'] != 'resync') {
      waiting++;
      await h.future;
    }
    return super.send(message);
  }
}

void main() {
  late HeldSendRepo repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late ProviderContainer c;
  late AdminPanelsController ctrl;
  late DateTime now;

  AdminPanelsState st() => c.read(adminPanelsProvider);

  Future<void> prepare() async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5)],
    ];
    await ctrl.open('reason');
    await ctrl.refresh();
    expect(st().hasSnapshot, isTrue);
  }

  setUp(() {
    repo = HeldSendRepo();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore();
    now = DateTime.utc(2026, 1, 1, 12);
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  test('A1: a send that succeeds after a lock writes no answer into the closed panels', () async {
    await prepare();
    repo.hold = Completer<void>();
    final f = ctrl.sendTalk('one', conv: 'c:1');
    await pumpEventQueue();
    expect(repo.waiting, 1, reason: 'setup: on its way');
    ctrl.setForeground(false);
    expect(ctrl.lock(), isTrue);
    final before = st().answers.length;
    repo.hold!.complete();
    await f;
    await pumpEventQueue();
    expect(st().answers.length, before);
    expect(
      st().answers.where((a) => a.status == AdminAnswerStatus.sent),
      isEmpty,
    );
    expect(st().hasSnapshot, isFalse);
    expect(st().gate, isNot(AdminGate.ready));
  });

  test(
    'A2: a send refused after a lock asks for no status and opens nothing',
    () async {
      await prepare();
      repo.hold = Completer<void>();
      final f = ctrl.sendTalk('one', conv: 'c:1');
      await pumpEventQueue();
      ctrl.setForeground(false);
      expect(ctrl.lock(), isTrue);
      repo.sendResult = const Err(DeniedFailure());
      final asked = repo.statusCalls;
      repo.hold!.complete();
      await f;
      await pumpEventQueue();
      expect(st().gate, isNot(AdminGate.ready));
      expect(st().hasSnapshot, isFalse);
      expect(st().failure, isNull);
      expect(repo.statusCalls, inInclusiveRange(asked, asked + 1));
    },
  );

  test('A3: guard: without a lock the answer is kept', () async {
    await prepare();
    repo.hold = Completer<void>();
    final f = ctrl.sendTalk('one', conv: 'c:1');
    await pumpEventQueue();
    repo.hold!.complete();
    await f;
    await pumpEventQueue();
    expect(st().answers, hasLength(1));
  });

  test('B1: a message that went out on both roads carries the same id, so the computer applies it once', () async {
    final rig = TwoRoadRig()..start();
    addTearDown(rig.dispose);
    rig.rail.next = AdminRail.direct;
    rig.direct.snapshotOnResync = [
      snapRow(1, 1, snapId: 'd1', cursor: 5, items: [qItem('Q-1')]),
    ];
    await rig.open();
    await rig.poll();
    await rig.ctrl.sendTalk('one', conv: 'c:1');
    expect(rig.direct.sent, hasLength(1));
    // Four minutes without an answer from the computer.
    await rig.poll(road: AdminRail.cloud, after: const Duration(minutes: 4));
    await rig.poll();
    expect(rig.cloud.sent, isEmpty, reason: 'not sent again by itself');
    expect(rig.state.answers, hasLength(1), reason: 'the message is not lost');
    final failed = rig.state.answers.single;
    expect(failed.status, isNot(AdminAnswerStatus.sent));
    expect(await rig.ctrl.retryAnswer(failed), isNull);
    expect(rig.cloud.sent, hasLength(1));
    expect(rig.cloud.sent.single['text'], 'one');
    expect(rig.cloud.sent.single['answer_id'], isNotNull);
    expect(
      rig.cloud.sent.single['answer_id'],
      rig.direct.sent.single['answer_id'],
    );
  });

  test('a message the direct road refused: the owner is told, nothing goes again by itself, and by hand it is a new message', () async {
    final rig = TwoRoadRig()..start();
    addTearDown(rig.dispose);
    rig.rail.next = AdminRail.direct;
    rig.direct.snapshotOnResync = [
      snapRow(1, 1, snapId: 'd1', cursor: 5, items: [qItem('Q-1')]),
    ];
    await rig.open();
    await rig.poll();
    rig.direct.sendFailure = const NetworkFailure('x');
    expect(
      await rig.ctrl.sendTalk('one', conv: 'c:1'),
      isA<NetworkFailure>(),
      reason: 'the text field keeps the text on a failure',
    );
    await rig.poll(road: AdminRail.cloud);
    await rig.poll();
    expect(rig.cloud.sent, isEmpty, reason: 'not sent again by itself');
    expect(rig.state.answers, isEmpty, reason: 'not shown as delivered');
    expect(await rig.ctrl.sendTalk('one', conv: 'c:1'), isNull);
    expect(rig.cloud.sent.single['text'], 'one');
    expect(
      rig.cloud.sent.single['answer_id'],
      isNot(rig.direct.sent.single['answer_id']),
    );
  });
}

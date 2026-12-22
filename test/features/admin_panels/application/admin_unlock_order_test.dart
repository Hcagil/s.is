// test/features/admin_panels/application/admin_unlock_order_test.dart
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot.dart';
import 'package:sis/features/admin_panels/domain/admin_snapshot_store.dart';

import 'admin_fakes.dart';

/// A repository that delays the completion of [status] until
/// [hold] is completed. It records whether the status call
/// has started in [waiting].
class HeldRepo extends FakeAdminRepository {
  Completer<void>? hold;
  int waiting = 0;

  Future<void> _wait() async {
    final h = hold;
    if (h == null) return;
    waiting++;
    await h.future;
  }

  @override
  Future<Result<AdminStatus?>> status() async {
    await _wait();
    return super.status();
  }

  @override
  Future<Result<AdminStatus>> startLink() async {
    await _wait();
    return super.startLink();
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) async {
    await _wait();
    return super.confirmLink(shownCode);
  }
}

void main() {
  const names = [
    'starting a link',
    'confirming a link',
    'checking a link',
    'the status after a refused send',
  ];

  late HeldRepo repo;
  late FakeAdminUnlock unlock;
  late FakeAdminSnapshotStore store;
  late ProviderContainer c;
  late AdminPanelsController ctrl;

  setUp(() {
    repo = HeldRepo();
    unlock = FakeAdminUnlock();
    store = FakeAdminSnapshotStore()
      ..saved = AdminSavedSnapshot(
        epoch: 1,
        lastId: 3,
        snapshot: AdminSnapshot.full(
          [qItem('Q-1')],
          cursor: 4,
          truncated: false,
        ),
      );

    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  AdminPanelsState st() => c.read(adminPanelsProvider);

  void closed(String why) {
    expect(st().gate, isNot(AdminGate.ready), reason: why);
    expect(st().hasSnapshot, isFalse, reason: why);
  }

  Future<void> run(String name) async {
    switch (name) {
      case 'starting a link':
        await ctrl.startLink();
        break;
      case 'confirming a link':
        await ctrl.confirmLink('code');
        break;
      case 'checking a link':
        await ctrl.checkLink();
        break;
      case 'the status after a refused send':
        repo.sendResult = const Err(DeniedFailure());
        await ctrl.answerQuestion('Q-1', 'a');
        break;
      default:
        throw ArgumentError('unknown name $name');
    }
  }

  Future<({Future<void> call})> held(String name) async {
    // A link is checked only while it is not finished.
    final linking = name == 'checking a link';
    if (linking) {
      repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.confirm, epoch: 1),
      );
    }
    await ctrl.open('r');
    await pumpEventQueue();
    expect(
      st().gate,
      linking ? AdminGate.link : AdminGate.ready,
      reason: 'setup: open',
    );
    repo.statusResult = const Ok(AdminStatus(AdminLinkPhase.linked, epoch: 1));
    repo.hold = Completer<void>();
    final f = run(name);
    await pumpEventQueue();
    expect(
      repo.waiting,
      greaterThan(0),
      reason: 'setup: the answer is on its way',
    );
    ctrl.setForeground(false);
    expect(ctrl.lock(), isTrue);
    return (call: f);
  }

  void answer() {
    final h = repo.hold!;
    repo.hold = null;
    h.complete();
  }

  for (final name in names) {
    test(
      '$name: a lock while the answer is on its way stays locked, the next unlock works',
      () async {
        final h = await held(name);
        answer();
        await h.call;
        await pumpEventQueue();
        closed('after the answer');
        repo.sendResult = null;
        await ctrl.open('r');
        await pumpEventQueue();
        expect(st().gate, AdminGate.ready);
        expect(
          st().hasSnapshot,
          name != 'checking a link',
          reason: 'an unfinished link has no saved rows',
        );
      },
    );

    test(
      '$name: the owner comes straight back, nothing is ready behind the prompt, cancel keeps it closed',
      () async {
        final h = await held(name);
        unlock.hold = Completer<AdminUnlockResult>();
        final opening = ctrl.open('r');
        await pumpEventQueue();
        answer();
        await h.call;
        await pumpEventQueue();
        closed('behind the prompt');
        unlock.hold!.complete(AdminUnlockResult.cancelled);
        await opening;
        await pumpEventQueue();
        closed('after cancel');
      },
    );

    test('$name: the owner comes straight back and unlocks: open', () async {
      final h = await held(name);
      unlock.hold = Completer<AdminUnlockResult>();
      final opening = ctrl.open('r');
      await pumpEventQueue();
      answer();
      await h.call;
      await pumpEventQueue();
      closed('behind the prompt');
      repo.sendResult = null;
      unlock.hold!.complete(AdminUnlockResult.ok);
      await opening;
      await pumpEventQueue();
      expect(st().gate, AdminGate.ready);
      expect(
        st().hasSnapshot,
        name != 'checking a link',
        reason: 'an unfinished link has no saved rows',
      );
    });
  }

  test(
    'a send that starts while the prompt is open and is refused opens nothing',
    () async {
      await ctrl.open('r');
      expect(st().gate, AdminGate.ready);
      ctrl.setForeground(false);
      expect(ctrl.lock(), isTrue);
      unlock.hold = Completer();
      final opening = ctrl.open('r');
      await pumpEventQueue();
      repo.sendResult = const Err(DeniedFailure());
      await ctrl.answerQuestion('Q-1', 'a');
      await pumpEventQueue();
      closed('behind the prompt');
      unlock.hold!.complete(AdminUnlockResult.cancelled);
      await opening;
      await pumpEventQueue();
      closed('after cancel');
      await ctrl.answerQuestion('Q-1', 'a');
      await pumpEventQueue();
      closed('a refused send after cancel');
    },
  );

  test(
    'a send that starts after a lock and is refused opens nothing',
    () async {
      await ctrl.open('r');
      expect(st().gate, AdminGate.ready);
      ctrl.setForeground(false);
      expect(ctrl.lock(), isTrue);
      repo.sendResult = const Err(DeniedFailure());
      await ctrl.answerQuestion('Q-1', 'a');
      await pumpEventQueue();
      closed('locked, nobody unlocked');
    },
  );

  test('two opens at once open the panels', () async {
    unlock.hold = Completer();
    final a = ctrl.open('r');
    final b = ctrl.open('r');
    await pumpEventQueue();
    expect(st().gate, isNot(AdminGate.ready));
    unlock.hold!.complete(AdminUnlockResult.ok);
    await a;
    await b;
    await pumpEventQueue();
    expect(st().gate, AdminGate.ready);
    expect(st().hasSnapshot, isTrue);
  });

  test(
    'a first link on a new phone: start, confirm, ready after one unlock',
    () async {
      store.saved = null;
      repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
      );
      await ctrl.open('r');
      expect(st().gate, AdminGate.link);
      repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.linked, epoch: 1),
      );
      await ctrl.startLink();
      await ctrl.confirmLink('code');
      await ctrl.checkLink();
      await pumpEventQueue();
      expect(st().gate, AdminGate.ready);
      expect(unlock.calls, 1);
    },
  );

  test(
    'an unlock from before a lock or a newer opening does not count',
    () async {
      final first = Completer<AdminUnlockResult>();
      unlock.hold = first;
      final a = ctrl.open('r');
      await pumpEventQueue();
      ctrl.setForeground(false);
      ctrl.lock();
      unlock.hold = Completer<AdminUnlockResult>();
      final b = ctrl.open('r');
      await pumpEventQueue();
      expect(unlock.calls, 2, reason: 'setup: the second opening asks again');
      first.complete(AdminUnlockResult.ok);
      await pumpEventQueue();
      closed('the old unlock must not open the new opening');
      unlock.hold!.complete(AdminUnlockResult.cancelled);
      await a;
      await b;
      await pumpEventQueue();
      closed('no unlock succeeded for the latest opening');
    },
  );
}

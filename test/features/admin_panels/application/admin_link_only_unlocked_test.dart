// The link screen shows only while unlocked, and "Matches" never stores a link without the unlock.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_link_repo.dart';
import 'admin_fakes.dart';

void main() {
  late LinkRepo repo;
  late FakeAdminUnlock unlock;
  late ProviderContainer c;
  late AdminPanelsController ctrl;

  setUp(() {
    repo = LinkRepo();
    unlock = FakeAdminUnlock();
    c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      ],
    );
    addTearDown(c.dispose);
    c.listen(adminPanelsProvider, (_, _) {});
    ctrl = c.read(adminPanelsProvider.notifier);
  });

  AdminPanelsState st() => c.read(adminPanelsProvider);
  Future<void> within(Future<Object?> f) =>
      f.timeout(const Duration(seconds: 5));

  AdminStatus status(AdminLinkPhase p) => AdminStatus(p, epoch: 1);

  /// Opens the panels while the link is not finished: the link screen shows.
  Future<void> openLinking() async {
    repo.statusResult = Ok(status(AdminLinkPhase.confirm));
    await within(ctrl.open('r'));
    await pumpEventQueue();
    expect(st().gate, AdminGate.link, reason: 'setup: the link screen');
  }

  Future<void> run(String name) async {
    switch (name) {
      case 'a refused send':
        repo.sendResult = const Err(DeniedFailure());
        await ctrl.answerQuestion('Q-1', 'a');
        break;
      case 'starting a link':
        await ctrl.startLink();
        break;
      case 'checking a link':
        await ctrl.checkLink();
        break;
      default:
        throw ArgumentError(name);
    }
  }

  // A. late phase after cancelled prompt
  for (final name in ['a refused send', 'starting a link', 'checking a link']) {
    for (final phase in [
      AdminLinkPhase.unlinked,
      AdminLinkPhase.waiting,
      AdminLinkPhase.confirm,
      AdminLinkPhase.changed,
    ]) {
      test(
        '$name: a late "${phase.name}" after a cancelled prompt shows no link screen',
        () async {
          if (name == 'a refused send') {
            await within(ctrl.open('r'));
            await pumpEventQueue();
            expect(st().gate, AdminGate.ready, reason: 'setup');
          } else {
            await openLinking();
          }
          repo.statusResult = Ok(status(phase));
          repo.linkAnswer = Ok(status(phase));
          repo.hold = Completer<void>();
          final call = run(name);
          await pumpEventQueue();
          expect(repo.waiting, greaterThan(0), reason: 'setup: on its way');
          ctrl.setForeground(false);
          expect(ctrl.lock(), isTrue, reason: 'setup: locked');
          unlock.hold = Completer<AdminUnlockResult>();
          final opening = ctrl.open('r');
          await pumpEventQueue();
          unlock.hold!.complete(AdminUnlockResult.cancelled);
          await pumpEventQueue();
          repo.answer();
          await within(call);
          await within(opening);
          await pumpEventQueue();
          expect(
            st().gate,
            isNot(AdminGate.link),
            reason: 'the link screen only while unlocked',
          );
          expect(st().gate, isNot(AdminGate.ready));
          final before = repo.confirmCalls;
          await within(ctrl.confirmLink('code'));
          await pumpEventQueue();
          expect(
            repo.confirmCalls,
            before,
            reason: 'no link is stored without the unlock',
          );
          unlock.hold = null;
          repo.sendResult = null;
          ctrl.setForeground(true);
          await within(ctrl.open('r'));
          await pumpEventQueue();
          expect(
            st().gate,
            AdminGate.link,
            reason: 'after the unlock the link screen shows',
          );
        },
      );
    }
  }

  // B. locked: "Matches" stores nothing
  test('locked: "Matches" stores nothing', () async {
    await openLinking();
    ctrl.setForeground(false);
    expect(ctrl.lock(), isTrue);
    await within(ctrl.confirmLink('code'));
    await pumpEventQueue();
    expect(repo.confirmCalls, 0);
    expect(st().gate, isNot(AdminGate.ready));
    expect(st().gate, isNot(AdminGate.link));
  });

  // C. prompt open: "Matches" stores nothing
  test('prompt open: "Matches" stores nothing', () async {
    await openLinking();
    ctrl.setForeground(false);
    expect(ctrl.lock(), isTrue);
    unlock.hold = Completer<AdminUnlockResult>();
    final opening = ctrl.open('r');
    await pumpEventQueue();
    await within(ctrl.confirmLink('code'));
    expect(repo.confirmCalls, 0);
    unlock.hold!.complete(AdminUnlockResult.cancelled);
    await within(opening);
    await pumpEventQueue();
    expect(repo.confirmCalls, 0);
    expect(st().gate, isNot(AdminGate.link));
  });

  // D. unlocked: "Matches" stores the link
  test('unlocked: "Matches" stores the link', () async {
    await openLinking();
    repo.statusResult = Ok(status(AdminLinkPhase.linked));
    await within(ctrl.confirmLink('code'));
    await pumpEventQueue();
    expect(repo.confirmCalls, 1);
    expect(st().gate, AdminGate.ready);
  });
}

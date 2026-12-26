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

  group('two openings at once', () {
    test('both while the prompt is open: one prompt', () async {
      unlock.hold = Completer<AdminUnlockResult>();
      final a = ctrl.open('r');
      final b = ctrl.open('r');
      await pumpEventQueue();
      expect(unlock.calls, 1, reason: 'one prompt');
      unlock.hold!.complete(AdminUnlockResult.ok);
      await within(a);
      await within(b);
      await pumpEventQueue();
      expect(unlock.calls, 1, reason: 'still one');
      expect(st().gate, AdminGate.ready);
    });

    test('the second comes a moment later: one prompt', () async {
      unlock.hold = Completer<AdminUnlockResult>();
      final a = ctrl.open('r');
      await pumpEventQueue();
      final b = ctrl.open('r');
      await pumpEventQueue();
      expect(unlock.calls, 1, reason: 'one prompt');
      unlock.hold!.complete(AdminUnlockResult.ok);
      await within(a);
      await within(b);
      await pumpEventQueue();
      expect(unlock.calls, 1, reason: 'still one');
      expect(st().gate, AdminGate.ready);
    });

    test('the second comes after the unlock while the status is still read: one prompt', () async {
      repo.hold = Completer<void>();
      final a = ctrl.open('r');
      await pumpEventQueue();
      final b = ctrl.open('r');
      await pumpEventQueue();
      repo.answer();
      await within(a);
      await within(b);
      await pumpEventQueue();
      expect(unlock.calls, 1);
      expect(st().gate, AdminGate.ready);
    });

    test(
      'cancelled: both end after one prompt, the next opening asks again',
      () async {
        unlock.hold = Completer<AdminUnlockResult>();
        final a = ctrl.open('r');
        final b = ctrl.open('r');
        await pumpEventQueue();
        unlock.hold!.complete(AdminUnlockResult.cancelled);
        await within(a);
        await within(b);
        await pumpEventQueue();
        expect(unlock.calls, 1);
        expect(st().gate, isNot(AdminGate.ready));
        unlock.hold = null;
        await within(ctrl.open('r'));
        await pumpEventQueue();
        expect(unlock.calls, 2);
        expect(st().gate, AdminGate.ready);
      },
    );
  });

  group('the busy sign of linking ends', () {
    Future<({Future<Object?> f})> busyThenLocked(
      Future<Object?> Function() call,
    ) async {
      repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.confirm, epoch: 1),
      );
      await within(ctrl.open('r'));
      await pumpEventQueue();
      expect(st().gate, AdminGate.link, reason: 'setup');
      expect(st().linkBusy, isFalse, reason: 'setup');
      repo.hold = Completer<void>();
      final f = call();
      await pumpEventQueue();
      expect(st().linkBusy, isTrue, reason: 'setup: busy');
      repo.statusResult = const Ok(
        AdminStatus(AdminLinkPhase.linked, epoch: 1),
      );
      ctrl.setForeground(false);
      expect(ctrl.lock(), isTrue, reason: 'setup: locked');
      return (f: f);
    }

    final tests = <String, Future<Object?> Function()>{
      'starting a link': () async {
        await ctrl.startLink();
        return null;
      },
      'confirming a link': () async {
        await ctrl.confirmLink('code');
        return null;
      },
    };

    for (final entry in tests.entries) {
      final name = entry.key;
      final call = entry.value;

      test('$name: "linked" arrives after a lock: not busy any more', () async {
        final r = await busyThenLocked(call);
        repo.answer();
        await within(r.f);
        await pumpEventQueue();
        expect(st().linkBusy, isFalse, reason: 'after the answer');
        expect(st().gate, isNot(AdminGate.ready));
      });

      test(
        '$name: "linked" arrives behind the prompt, then cancel: not busy any more',
        () async {
          final r = await busyThenLocked(call);
          unlock.hold = Completer<AdminUnlockResult>();
          final opening = ctrl.open('r');
          await pumpEventQueue();
          repo.answer();
          await within(r.f);
          await pumpEventQueue();
          expect(st().linkBusy, isFalse, reason: 'behind the prompt');
          unlock.hold!.complete(AdminUnlockResult.cancelled);
          await within(opening);
          await pumpEventQueue();
          expect(st().linkBusy, isFalse, reason: 'after cancel');
          expect(st().gate, isNot(AdminGate.ready));
        },
      );
    }
  });
}

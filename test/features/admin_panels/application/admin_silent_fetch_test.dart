import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_async/fake_async.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import 'admin_fakes.dart';

const fetch = 'admin_view_fetch';

class Scene {
  Scene(this.a) {
    unawaited(rig.saveKeys(directRail: true));
    a.flushMicrotasks();
    c.listen(adminPanelsProvider, (_, _) {});
  }

  final FakeAsync a;
  final DoorRig rig = DoorRig();
  DateTime now = DateTime.utc(2026, 1, 1, 12);

  late final ProviderContainer c = ProviderContainer(
    overrides: [
      adminPanelsRepositoryProvider.overrideWithValue(rig.repo),
      adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
      adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      adminSeenStoreProvider.overrideWithValue(
        FakeAdminSeenStore()
          ..saved = {
            'talk': <String>{},
            'questions': <String>{},
            'tasks': <String>{},
          },
      ),
      adminClockProvider.overrideWithValue(() => now),
    ],
  );

  late final AdminPanelsController ctrl = c.read(adminPanelsProvider.notifier);

  void sec(int n) {
    for (var i = 0; i < n; i++) {
      now = now.add(const Duration(seconds: 1));
      rig.nowSec++;
      a.elapse(const Duration(seconds: 1));
      a.flushMicrotasks();
    }
  }

  void open() {
    unawaited(ctrl.open('reason'));
    a.flushMicrotasks();
    ctrl.setForeground(true);
    a.flushMicrotasks();
  }

  /// The door passes its probe, then goes silent from the first fetch on.
  void hang() {
    rig.doorHttp.silentFrom = fetch;
    open();
    sec(6);
    expect(
      rig.doorHttp.count(fetch),
      1,
      reason: 'setup: the direct fetch hangs',
    );
    expect(
      rig.cloudHttp.count(fetch),
      0,
      reason: 'setup: nothing from the cloud yet',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  test('a direct fetch that never answers ends within 120 s and the polls use the cloud', () {
    fakeAsync((a) {
      final s = Scene(a);
      s.hang();
      s.sec(114);
      expect(s.rig.tunnel.rail, AdminRail.cloud);
      expect(s.rig.cloudHttp.count(fetch), greaterThan(0));
      s.c.dispose();
    });
  });

  test('after a silent direct fetch a push refresh works again', () {
    fakeAsync((a) {
      final s = Scene(a);
      s.hang();
      s.ctrl.setForeground(false);
      s.sec(114);
      final before = s.rig.cloudHttp.count(fetch);
      unawaited(s.ctrl.refresh());
      s.sec(10);
      expect(s.rig.cloudHttp.count(fetch), greaterThan(before));
      s.c.dispose();
    });
  });

  test('after a silent direct fetch the reconnect tap works again', () {
    fakeAsync((a) {
      final s = Scene(a);
      s.hang();
      s.ctrl.setForeground(false);
      s.sec(114);
      final before = s.rig.cloudHttp.count(fetch);
      unawaited(s.ctrl.reconnect());
      s.sec(10);
      expect(s.rig.cloudHttp.count(fetch), greaterThan(before));
      s.c.dispose();
    });
  });

  test('guard: while the door answers, polls keep using the direct road', () {
    fakeAsync((a) {
      final s = Scene(a);
      s.open();
      s.sec(30);
      expect(s.rig.tunnel.rail, AdminRail.direct);
      expect(s.rig.doorHttp.count(fetch), greaterThan(3));
      s.c.dispose();
    });
  });
}

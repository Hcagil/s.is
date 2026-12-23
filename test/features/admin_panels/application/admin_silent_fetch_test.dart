import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import 'admin_fakes.dart';

const fetch = 'admin_view_fetch';

/// Runs [body] with timers 100 times faster (closing a SupabaseClient waits for
/// a real isolate, so fakeAsync cannot be used here).
Future<void> fast(Future<void> Function() body) => runZoned(
  body,
  zoneSpecification: ZoneSpecification(
    createTimer: (self, parent, zone, d, f) =>
        parent.createTimer(zone, d ~/ 100, f),
    createPeriodicTimer: (self, parent, zone, d, f) =>
        parent.createPeriodicTimer(zone, d ~/ 100, f),
  ),
);

class Scene {
  Scene._();

  static Future<Scene> start() async {
    final s = Scene._();
    await s.rig.saveKeys(directRail: true);
    s.c.listen(adminPanelsProvider, (_, _) {});
    return s;
  }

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

  Future<void> sec(int n) async {
    for (var i = 0; i < n; i++) {
      now = now.add(const Duration(seconds: 1));
      rig.nowSec++;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
  }

  Future<void> open() async {
    await ctrl.open('reason');
    ctrl.setForeground(true);
  }

  /// The door passes its probe, then goes silent from the first fetch on.
  Future<void> hang() async {
    rig.doorHttp.silentFrom = fetch;
    unawaited(open());
    await sec(6);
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

  test(
    'a direct fetch that never answers ends within 120 s and the polls use the cloud',
    () => fast(() async {
      final s = await Scene.start();
      addTearDown(s.c.dispose);
      await s.hang();
      await s.sec(114);
      expect(s.rig.tunnel.rail, AdminRail.cloud);
      expect(s.rig.cloudHttp.count(fetch), greaterThan(0));
    }),
  );

  test(
    'after a silent direct fetch a push refresh works again',
    () => fast(() async {
      final s = await Scene.start();
      addTearDown(s.c.dispose);
      await s.hang();
      s.ctrl.setForeground(false);
      await s.sec(114);
      final before = s.rig.cloudHttp.count(fetch);
      unawaited(s.ctrl.refresh());
      await s.sec(10);
      expect(s.rig.cloudHttp.count(fetch), greaterThan(before));
    }),
  );

  test(
    'after a silent direct fetch the reconnect tap works again',
    () => fast(() async {
      final s = await Scene.start();
      addTearDown(s.c.dispose);
      await s.hang();
      s.ctrl.setForeground(false);
      await s.sec(114);
      final before = s.rig.cloudHttp.count(fetch);
      unawaited(s.ctrl.reconnect());
      await s.sec(10);
      expect(s.rig.cloudHttp.count(fetch), greaterThan(before));
    }),
  );

  test(
    'guard: while the door answers, polls keep using the direct road',
    () => fast(() async {
      final s = await Scene.start();
      addTearDown(s.c.dispose);
      await s.open();
      await s.sec(30);
      expect(s.rig.tunnel.rail, AdminRail.direct);
      expect(s.rig.doorHttp.count(fetch), greaterThan(3));
    }),
  );
}

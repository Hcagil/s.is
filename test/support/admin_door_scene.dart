import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import 'admin_door_rig.dart';
import '../features/admin_panels/application/admin_fakes.dart';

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

class DoorScene {
  DoorScene._();

  static Future<DoorScene> start() async {
    final s = DoorScene._();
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

  AdminPanelsState get state => c.read(adminPanelsProvider);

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

  /// Opens the panels and waits until the direct road is in use.
  static Future<DoorScene> onDirect() async {
    final s = await DoorScene.start();
    addTearDown(s.c.dispose);
    await s.open();
    await s.sec(6);
    expect(s.rig.tunnel.rail, AdminRail.direct, reason: 'setup: direct road');
    return s;
  }
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../features/admin_panels/application/admin_file_fakes.dart';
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

/// Uploads that end when the test says so; notes the road each upload started on.
class DoorTransfer extends FakeAdminFileTransfer {
  DoorTransfer(this.road);
  final AdminRail Function() road;
  final List<AdminRail> roads = [];
  Completer<void>? hold;

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    roads.add(road());
    uploads.add((
      srcPath: srcPath,
      name: name,
      mime: mime,
      conv: conv,
      text: text,
    ));
    await hold?.future;
    return Ok(
      testPointer(
        dir: AdminFileDir.up,
        name: name,
        mime: mime,
        conv: conv,
        text: text,
      ),
    );
  }
}

class DoorScene {
  DoorScene._(this.rig);

  static Future<DoorScene> start({
    Duration probeLimit = const Duration(seconds: 5),
  }) async {
    final s = DoorScene._(DoorRig(probeLimit: probeLimit));
    await s.rig.saveKeys(directRail: true);
    s.c.listen(adminPanelsProvider, (_, _) {});
    return s;
  }

  final DoorRig rig;
  DateTime now = DateTime.utc(2026, 1, 1, 12);

  late final DoorTransfer transfer = DoorTransfer(() => rig.tunnel.rail);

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
      adminFileTransferProvider.overrideWithValue(transfer),
      adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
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
  static Future<DoorScene> onDirect({
    Duration probeLimit = const Duration(seconds: 5),
  }) async {
    final s = await DoorScene.start(probeLimit: probeLimit);
    addTearDown(s.c.dispose);
    await s.open();
    await s.sec(6);
    expect(s.rig.tunnel.rail, AdminRail.direct, reason: 'setup: direct road');
    return s;
  }

  /// Goes on in steps of 0.1 s until the app left the direct road, at most [max] seconds: the worst moment to send something.
  Future<void> worstMoment(int max) async {
    for (var i = 0; i < max * 10 && rig.tunnel.rail == AdminRail.direct; i++) {
      now = now.add(const Duration(milliseconds: 100));
      if (i % 10 == 9) rig.nowSec++;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Sends one file from the Talk box; null when it was sent.
  Future<Object?> sendFile(String name) => c
      .read(adminFilesProvider.notifier)
      .send(
        path: '/p/$name',
        name: name,
        mime: 'image/png',
        size: 538000,
        conv: 'c:1',
      );
}

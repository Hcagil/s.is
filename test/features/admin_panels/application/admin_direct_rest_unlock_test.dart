import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart';
import '../../../support/admin_road_http.dart';

/// On the direct road, then every call to the door fails: the app leaves it and rests.
Future<DoorScene> resting() async {
  final s = await DoorScene.onDirect(probeLimit: const Duration(seconds: 3));
  s.rig.doorHttp.next['admin_view_fetch'] = [brokenCall, brokenCall];
  await s.sec(15);
  expect(
    s.rig.doorHttp.next['admin_view_fetch'],
    isEmpty,
    reason: 'setup: both reads failed',
  );
  expect(
    s.rig.tunnel.rail,
    AdminRail.cloud,
    reason: 'setup: left the direct road',
  );
  final calls = s.rig.doorHttp.calls.length;
  await s.sec(6);
  expect(s.rig.doorHttp.calls.length, calls, reason: 'setup: resting');
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  test('U1 unlock during a rest is exactly one try', () async {
    await fast(() async {
      final s = await resting();
      s.rig.doorHttp.cut = true;
      final before = s.rig.doorHttp.calls.length;
      s.ctrl.lock();
      await s.ctrl.open('reason');
      await s.sec(3);
      expect(
        s.rig.doorHttp.calls.length,
        before + 1,
        reason: 'unlock should trigger a try',
      );
    });
  });

  test('U2 unlock with no rest is as on main', () async {
    await fast(() async {
      final s = await DoorScene.onDirect(
        probeLimit: const Duration(seconds: 3),
      );
      await s.sec(2);
      s.ctrl.lock();
      await s.sec(2);
      final before = s.rig.doorHttp.calls.length;
      await s.ctrl.open('reason');
      await s.sec(3);
      expect(
        s.rig.doorHttp.calls.length - before,
        6,
        reason: 'same door calls as without the repair',
      );
    });
  });

  test(
    'U3 a locked page makes no try, and the next unlock makes one',
    () async {
      await fast(() async {
        final s = await resting();
        s.rig.doorHttp.cut = true;
        s.ctrl.lock();
        final before = s.rig.doorHttp.calls.length;
        s.ctrl.setForeground(false);
        await s.sec(1);
        s.ctrl.setForeground(true);
        await s.sec(8);
        expect(
          s.rig.doorHttp.calls.length,
          before,
          reason: 'no try while page locked',
        );
        await s.ctrl.open('reason');
        await s.sec(3);
        expect(
          s.rig.doorHttp.calls.length,
          before + 1,
          reason: 'unlock should trigger a try',
        );
      });
    },
  );

  test('U4 a page never unlocked makes no try', () async {
    await fast(() async {
      final s = await DoorScene.start(probeLimit: const Duration(seconds: 3));
      addTearDown(s.c.dispose);
      s.ctrl.setForeground(true);
      await s.sec(20);
      expect(s.rig.doorHttp.calls, isEmpty, reason: 'no tries yet');
      await s.ctrl.open('reason');
      await s.sec(6);
      expect(s.rig.doorHttp.calls, isNotEmpty, reason: 'tries after unlock');
    });
  });
}

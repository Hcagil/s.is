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

  test(
    'unlock ends the rest: the working door is used again at once',
    () async {
      await fast(() async {
        final s = await resting();
        s.rig.doorHttp.cut = false;
        s.ctrl.lock();
        await s.open();
        await s.sec(8);
        expect(
          s.rig.tunnel.rail,
          AdminRail.direct,
          reason: 'unlock should resume direct',
        );
      });
    },
  );

  test(
    'resume ends the rest: the working door is used again at once',
    () async {
      await fast(() async {
        final s = await resting();
        s.rig.doorHttp.cut = false;
        s.ctrl.setForeground(false);
        await s.sec(2);
        s.ctrl.setForeground(true);
        await s.sec(8);
        expect(
          s.rig.tunnel.rail,
          AdminRail.direct,
          reason: 'resume should resume direct',
        );
      });
    },
  );

  test('unlock starts one new try', () async {
    await fast(() async {
      final s = await resting();
      s.rig.doorHttp.cut = true;
      final before = s.rig.doorHttp.calls.length;
      s.ctrl.lock();
      await s.open();
      await s.sec(3);
      expect(
        s.rig.doorHttp.calls.length,
        before + 1,
        reason: 'unlock should trigger a try',
      );
    });
  });

  test('resume starts one new try', () async {
    await fast(() async {
      final s = await resting();
      s.rig.doorHttp.cut = true;
      s.ctrl.setForeground(false);
      await s.sec(2);
      final before = s.rig.doorHttp.calls.length;
      s.ctrl.setForeground(true);
      await s.sec(3);
      expect(
        s.rig.doorHttp.calls.length,
        before + 1,
        reason: 'resume should trigger a try',
      );
    });
  });

  test(
    'guard: without unlock or resume the rest stays, and ends by itself',
    () async {
      await fast(() async {
        final s = await resting();
        s.rig.doorHttp.cut = false;
        final before = s.rig.doorHttp.calls.length;
        await s.sec(8);
        expect(
          s.rig.doorHttp.calls.length,
          before,
          reason: 'no action should keep rest',
        );
        await s.sec(40);
        expect(
          s.rig.tunnel.rail,
          AdminRail.direct,
          reason: 'rest should end automatically',
        );
      });
    },
  );

  test('guard: no try while the app is in the background', () async {
    await fast(() async {
      final s = await resting();
      s.rig.doorHttp.cut = false;
      s.ctrl.setForeground(false);
      final before = s.rig.doorHttp.calls.length;
      await s.sec(60);
      expect(
        s.rig.doorHttp.calls.length,
        before,
        reason: 'background should suppress tries',
      );
    });
  });
}

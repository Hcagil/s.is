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
    'C1 computer off, failing at once: tries per minute after the return',
    () async {
      await fast(() async {
        final s = await resting();
        s.rig.doorHttp.cut = true;
        s.ctrl.setForeground(false);
        await s.sec(2);
        s.ctrl.setForeground(true);
        for (var minute = 1; minute <= 3; minute++) {
          final before = s.rig.doorHttp.calls.length;
          await s.sec(60);
          final after = s.rig.doorHttp.calls.length;
          expect(
            after - before,
            greaterThanOrEqualTo(1),
            reason: 'minute $minute should have at least one try',
          );
        }
      });
    },
  );

  test(
    'C2 computer off, never answering: tries per minute after the return',
    () async {
      await fast(() async {
        final s = await resting();
        s.rig.doorHttp.dead = true;
        s.ctrl.setForeground(false);
        await s.sec(2);
        s.ctrl.setForeground(true);
        for (var minute = 1; minute <= 3; minute++) {
          final before = s.rig.doorHttp.calls.length;
          await s.sec(60);
          final after = s.rig.doorHttp.calls.length;
          expect(
            after - before,
            greaterThanOrEqualTo(1),
            reason: 'minute $minute should have at least one try',
          );
        }
      });
    },
  );

  test('C3 quick leave and return: at most 3 tries at once', () async {
    await fast(() async {
      final s = await resting();
      s.rig.doorHttp.dead = true;
      s.ctrl.setForeground(false);
      await s.sec(1);
      final before = s.rig.doorHttp.calls.length;
      for (var i = 0; i < 8; i++) {
        s.ctrl.setForeground(true);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        s.ctrl.setForeground(false);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final n = s.rig.doorHttp.calls.length - before;
      expect(
        n,
        greaterThanOrEqualTo(1),
        reason: 'should have at least one try',
      );
      expect(n, lessThanOrEqualTo(3), reason: 'should not exceed three tries');
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  test(
    'the whole app, a door whose checks are good but whose fetches always fail: '
    'every stay on the cloud is about twice as long as the one before',
    () async {
      await fast(() async {
        final s = await DoorScene.onDirect();
        s.rig.doorHttp.refusing['admin_view_fetch'] = (500, 'XX000');
        final stays = <int>[];
        var on = 0;
        for (var i = 0; i < 400 && stays.length < 3; i++) {
          await s.sec(1);
          if (s.rig.tunnel.rail == AdminRail.cloud) {
            on++;
          } else if (on > 0) {
            stays.add(on);
            on = 0;
          }
        }
        // The seconds are not exact here: the test clock and the timers drift.
        expect(stays, hasLength(3), reason: 'it always comes back');
        expect(stays[0], inInclusiveRange(15, 32), reason: '30 s: $stays');
        expect(stays[1], greaterThan(stays[0] * 1.5), reason: '60 s: $stays');
        expect(stays[2], greaterThan(stays[1] * 1.5), reason: '120 s: $stays');
      });
    },
  );
}

// A door that refuses the key from the first check on, never used before, is left alone for 5 minutes after the second refusal.
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart' show fast;

const state = 'admin_view_state';
const endpoint = 'admin_view_endpoint';

Future<AdminRail> pass(DoorRig rig, {int after = 0}) async {
  rig.nowSec += after;
  await rig.repo.status();
  return rig.tunnel.rail;
}

/// The door refuses every check from the start; ends after the second refusal.
Future<DoorRig> refusedFromStart((int, String) answer) async {
  final rig = DoorRig();
  await rig.saveKeys();
  rig.doorHttp.refusing[state] = answer;
  for (var i = 0; i < 20 && rig.doorHttp.count(state) < 2; i++) {
    expect(await pass(rig, after: 5), AdminRail.cloud, reason: 'setup');
  }
  expect(rig.doorHttp.count(state), 2, reason: 'setup: refused twice');
  return rig;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const refusals = <String, (int, String)>{
    'token refused': (401, 'PGRST301'),
    'not allowed': (403, '42501'),
  };

  for (final e in refusals.entries) {
    test(
      '${e.key} from the start: no check and no extra cloud read for 5 minutes',
      () async {
        await fast(() async {
          final rig = await refusedFromStart(e.value);
          final reads = rig.cloudHttp.count(endpoint);
          final checks = <int>[];
          final cloudReads = <int>[];
          for (var s = 5; s <= 295; s += 5) {
            expect(await pass(rig, after: 5), AdminRail.cloud);
            checks.add(rig.doorHttp.count(state) - 2);
            cloudReads.add(rig.cloudHttp.count(endpoint) - reads);
          }
          expect(
            (checks.last, cloudReads.last),
            (0, 0),
            reason: 'checks per pass $checks, cloud reads per pass $cloudReads',
          );
        });
      },
    );

    test(
      '${e.key} from the start, the door answers again after the wait: used at once',
      () async {
        await fast(() async {
          final rig = await refusedFromStart(e.value);
          expect(await pass(rig, after: 299), AdminRail.cloud, reason: '299 s');
          rig.doorHttp.refusing.clear();
          expect(await pass(rig, after: 2), AdminRail.direct, reason: '301 s');
        });
      },
    );
  }
}

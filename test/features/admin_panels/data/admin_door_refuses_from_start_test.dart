// A door that always refuses the key is asked again only after growing waits: 30, 60, 120 and then always 300 s.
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

/// One pass every second; returns the seconds between two passes that asked the door, for the next [n] waits.
Future<List<int>> waits(DoorRig rig, int n) async {
  final found = <int>[];
  var seen = rig.doorHttp.calls.length;
  var since = 0;
  for (var s = 0; s < 1500 && found.length < n; s++) {
    final reads = rig.cloudHttp.count(endpoint);
    expect(await pass(rig, after: 1), AdminRail.cloud, reason: 'refused');
    since++;
    if (rig.doorHttp.calls.length == seen) {
      expect(
        rig.cloudHttp.count(endpoint),
        reads,
        reason: 'no cloud read in the wait',
      );
      continue;
    }
    found.add(since);
    since = 0;
    seen = rig.doorHttp.calls.length;
  }
  return found;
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
    for (final used in [false, true]) {
      final when = used ? 'after the direct road was used' : 'from the start';

      Future<DoorRig> refused() async {
        final rig = DoorRig();
        await rig.saveKeys();
        if (used) {
          expect(
            await pass(rig),
            AdminRail.direct,
            reason: 'setup: direct road',
          );
        }
        rig.doorHttp.refusing[state] = e.value;
        expect(
          await pass(rig, after: 5),
          AdminRail.cloud,
          reason: 'setup: refused',
        );
        expect(
          rig.doorHttp.calls,
          isNotEmpty,
          reason: 'setup: the door was asked',
        );
        return rig;
      }

      test('${e.key} $when: the waits grow to 300 s and stay there', () async {
        await fast(() async {
          final rig = await refused();
          expect(await waits(rig, 5), [30, 60, 120, 300, 300]);
        });
      });

      test(
        '${e.key} $when: a door that answers again is used right after the wait',
        () async {
          await fast(() async {
            final rig = await refused();
            expect(await waits(rig, 1), [30], reason: 'setup: the first wait');
            rig.doorHttp.refusing.clear();
            expect(await pass(rig, after: 59), AdminRail.cloud, reason: '59 s');
            expect(await pass(rig, after: 2), AdminRail.direct, reason: '61 s');
          });
        },
      );
    }
  }
}

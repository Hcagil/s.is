// A single refusal keeps the direct road, and a fault of the line or the server is no refusal.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart' show fast;

const state = 'admin_view_state';

/// One pass: the app reads its status and chooses the road.
Future<AdminRail> pass(DoorRig rig, {int after = 0}) async {
  rig.nowSec += after;
  await rig.repo.status();
  return rig.tunnel.rail;
}

Future<DoorRig> direct() async {
  final rig = DoorRig();
  await rig.saveKeys();
  expect(await pass(rig), AdminRail.direct, reason: 'setup: direct road');
  return rig;
}

/// Passes every 5 s until the door refused twice more; ends at the second refusal.
Future<void> refusedTwice(DoorRig rig) async {
  final from = rig.doorHttp.count(state);
  for (var i = 0; i < 20 && rig.doorHttp.count(state) < from + 2; i++) {
    await pass(rig, after: 5);
  }
  expect(
    rig.doorHttp.count(state),
    greaterThanOrEqualTo(from + 2),
    reason: 'setup: refused twice',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const refusals = <String, (int, String)>{
    'token refused': (401, 'PGRST301'),
    'not allowed': (403, '42501'),
  };

  const faults = [
    'server error',
    'no connection',
    'no answer in time',
    'too many requests',
  ];

  void fail(DoorRig rig, String fault) {
    switch (fault) {
      case 'server error':
        rig.doorHttp.failing.add(state);
        break;
      case 'no connection':
        rig.doorHttp.cut = true;
        break;
      case 'no answer in time':
        rig.doorHttp.silent.add(state);
        break;
      case 'too many requests':
        rig.doorHttp.refusing[state] = (400, 'RLMT1');
        break;
    }
  }

  void heal(DoorRig rig) {
    rig.doorHttp.failing.clear();
    rig.doorHttp.cut = false;
    rig.doorHttp.silent.clear();
    rig.doorHttp.refusing.clear();
  }

  for (final e in refusals.entries) {
    test('a single "${e.key}" does not start the wait', () async {
      await fast(() async {
        final rig = await direct();
        final row = rig.cloudHttp.endpointRow!;
        for (var round = 0; round < 3; round++) {
          rig.doorHttp.refusing[state] = e.value;
          rig.cloudHttp.endpointRow = () {
            rig.doorHttp.refusing.clear();
            return row();
          };
          expect(
            await pass(rig, after: 5),
            AdminRail.direct,
            reason: 'round $round: the second check of the same pass',
          );
          expect(rig.doorHttp.refusing, isEmpty, reason: 'setup: refused once');
        }
      });
    });
  }

  for (final fault in faults) {
    test(
      '$fault is no refusal: after two of them the door is asked again within 4 minutes',
      () async {
        await fast(() async {
          final rig = await direct();
          fail(rig, fault);
          await refusedTwice(rig);
          heal(rig);
          final calls = rig.doorHttp.calls.length;
          for (var s = 0; s < 240; s += 5) {
            await pass(rig, after: 5);
          }
          expect(
            rig.doorHttp.calls.length,
            greaterThan(calls),
            reason: 'asked again',
          );
          expect(rig.tunnel.rail, AdminRail.direct);
        });
      },
    );

    test(
      'one refusal between two of "$fault" does not start the wait',
      () async {
        await fast(() async {
          final rig = await direct();
          fail(rig, fault);
          await pass(rig, after: 5);
          heal(rig);
          final row = rig.cloudHttp.endpointRow!;
          rig.doorHttp.refusing[state] = refusals['token refused']!;
          rig.cloudHttp.endpointRow = () {
            rig.doorHttp.refusing.clear();
            fail(rig, fault);
            return row();
          };
          for (var s = 0; s < 120 && rig.cloudHttp.endpointRow != row; s += 5) {
            await pass(rig, after: 5);
            if (rig.doorHttp.refusing.isEmpty || fault == 'too many requests') {
              break;
            }
          }
          heal(rig);
          rig.cloudHttp.endpointRow = row;
          for (var s = 0; s < 240; s += 5) {
            await pass(rig, after: 5);
          }
          expect(rig.tunnel.rail, AdminRail.direct);
        });
      },
    );
  }
}

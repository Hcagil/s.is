// A door that refuses the key at the status check twice in a row is left alone for 5 minutes.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_door_scene.dart' show fast;

const state = 'admin_view_state';
const endpoint = 'admin_view_endpoint';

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
    test(
      '${e.key} twice in a row: no check and no extra cloud read for 5 minutes',
      () async {
        await fast(() async {
          final rig = await direct();
          rig.doorHttp.refusing[state] = e.value;
          await refusedTwice(rig);
          final calls = rig.doorHttp.calls.length;
          final reads = rig.cloudHttp.count(endpoint);
          for (var s = 0; s < 295; s += 5) {
            expect(await pass(rig, after: 5), AdminRail.cloud);
          }
          expect(
            rig.doorHttp.calls.length,
            calls,
            reason: 'the door is left alone',
          );
          expect(
            rig.cloudHttp.count(endpoint),
            reads,
            reason: 'no extra cloud read',
          );
        });
      },
    );

    test(
      '${e.key} twice, the door answers again after the wait: used at once',
      () async {
        await fast(() async {
          final rig = await direct();
          rig.doorHttp.refusing[state] = e.value;
          await refusedTwice(rig);
          expect(await pass(rig, after: 299), AdminRail.cloud, reason: '299 s');
          rig.doorHttp.refusing
              .clear(); // added line to allow door to answer again
          expect(await pass(rig, after: 2), AdminRail.direct, reason: '301 s');
        });
      },
    );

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
          await pass(rig, after: 5);
          expect(rig.doorHttp.refusing, isEmpty, reason: 'setup: refused once');
          expect(
            await pass(rig, after: 31),
            AdminRail.direct,
            reason: 'round $round',
          );
        }
      });
    });
  }

  for (final fault in faults) {
    test(
      '$fault is no refusal: after two of them the door is asked again within 5 minutes',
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

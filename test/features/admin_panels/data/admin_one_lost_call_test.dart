import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_road_http.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const fetch = 'admin_view_fetch';
  const send = 'admin_view_send';
  const state = 'admin_view_state';

  const faults = <String, ScriptedCall>{
    'no answer': lostCall,
    'connection closed': brokenCall,
    'server error': errorCall,
  };

  Future<AdminRail> road(DoorRig rig) async {
    await rig.repo.status();
    return rig.tunnel.rail;
  }

  Future<DoorRig> direct() async {
    final rig = DoorRig();
    await rig.saveKeys();
    expect(await road(rig), AdminRail.direct, reason: 'setup: direct road');
    return rig;
  }

  Future<Result<Object?>> call(DoorRig rig, String what) => what == fetch
      ? rig.repo.fetch(0)
      : rig.repo.send({'kind': 'talk', 'text': 'x', 'conv': 'c:1'});

  Future<void> failOnce(
    DoorRig rig,
    String what,
    String asked,
    ScriptedCall f,
  ) async {
    rig.doorHttp.next[asked] = [f];
    expect(
      await call(rig, what),
      isA<Err<Object?>>(),
      reason: 'setup: the call failed',
    );
    expect(
      rig.doorHttp.next[asked],
      isEmpty,
      reason: 'setup: the fault was used',
    );
  }

  Future<void> goesDirect(DoorRig rig, String what, String reason) async {
    final beforeDoor = rig.doorHttp.count(what);
    final beforeCloud = rig.cloudHttp.count(what);
    await call(rig, what);
    expect(
      rig.doorHttp.count(what),
      beforeDoor + 1,
      reason: '$reason: by the door',
    );
    expect(
      rig.cloudHttp.count(what),
      beforeCloud,
      reason: '$reason: not by the cloud',
    );
  }

  // GROUP 'one failed direct call'
  for (final what in [fetch, send]) {
    for (final asked in [what, state]) {
      for (final fault in faults.entries) {
        test(
          '$what: one $asked with ${fault.key}: 10 s later the direct road is used',
          () async {
            await fast(() async {
              final rig = await direct();
              await failOnce(rig, what, asked, fault.value);
              rig.nowSec += 10;
              expect(await road(rig), AdminRail.direct);
              await goesDirect(rig, what, 'the door works again');
            });
          },
        );
      }
    }
  }

  // GROUP 'a second failed direct call'
  for (final what in [fetch, send]) {
    test(
      '$what: a second failure 290 s after the first: the cloud for 5 minutes',
      () async {
        await fast(() async {
          final rig = await direct();
          await failOnce(rig, what, what, errorCall);
          rig.nowSec += 10;
          expect(
            await road(rig),
            AdminRail.direct,
            reason: 'after the first failure',
          );
          rig.nowSec += 280;
          expect(
            await road(rig),
            AdminRail.direct,
            reason: '290 s after the first',
          );
          await failOnce(rig, what, what, errorCall);
          expect(
            await road(rig),
            AdminRail.cloud,
            reason: 'two failures within 5 minutes',
          );
          rig.nowSec += 290;
          expect(
            await road(rig),
            AdminRail.cloud,
            reason: '290 s after the second',
          );
          rig.nowSec += 11;
          expect(
            await road(rig),
            AdminRail.direct,
            reason: '301 s after the second',
          );
        });
      },
    );

    test(
      '$what: a second failure 310 s after the first counts as a first one',
      () async {
        await fast(() async {
          final rig = await direct();
          await failOnce(rig, what, what, errorCall);
          rig.nowSec += 10;
          expect(
            await road(rig),
            AdminRail.direct,
            reason: 'after the first failure',
          );
          rig.nowSec += 300;
          expect(await road(rig), AdminRail.direct);
          await failOnce(rig, what, what, errorCall);
          rig.nowSec += 10;
          expect(
            await road(rig),
            AdminRail.direct,
            reason: 'the first failure is too old',
          );
        });
      },
    );
  }

  // GROUP 'two overlapping status checks'
  final overlapping = <String, List<ScriptedCall>>{
    'the good one starts first, the bad one ends last': [
      (after: const Duration(seconds: 1), what: OneCall.ok),
      (after: const Duration(seconds: 4), what: OneCall.error),
    ],
    'the bad one starts first and ends last': [
      (after: const Duration(seconds: 4), what: OneCall.error),
      (after: const Duration(seconds: 1), what: OneCall.ok),
    ],
    'the bad one starts first and ends first': [
      (after: const Duration(seconds: 1), what: OneCall.error),
      (after: const Duration(seconds: 4), what: OneCall.ok),
    ],
    'the good one starts first, the bad one gets no answer': [
      (after: const Duration(seconds: 1), what: OneCall.ok),
      lostCall,
    ],
    'the bad one starts first and gets no answer': [
      lostCall,
      (after: const Duration(seconds: 1), what: OneCall.ok),
    ],
  };

  for (final name in overlapping.keys) {
    test(name, () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.next[state] = overlapping[name]!;
        final one = rig.repo.status();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final two = rig.repo.status();
        await one;
        await two;
        expect(
          rig.tunnel.rail,
          AdminRail.direct,
          reason: 'the good check wins',
        );
        await goesDirect(rig, fetch, 'after both checks');
      });
    });
  }
}

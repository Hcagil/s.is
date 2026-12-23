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
  const state = 'admin_view_state';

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

  /// After one failed call, two checks overlap; [fates] is what happens to them in start order.
  /// Returns the road when both ended.
  Future<(DoorRig, AdminRail)> overlap(List<ScriptedCall> fates) async {
    final rig = await direct();
    rig.doorHttp.next[fetch] = [errorCall];
    expect(
      await rig.repo.fetch(0),
      isA<Err<Object?>>(),
      reason: 'setup: one failed call',
    );
    expect(rig.tunnel.rail, AdminRail.direct, reason: 'setup: still direct');
    rig.nowSec += 5;
    rig.doorHttp.next[state] = [...fates];
    final one = rig.repo.status();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final two = rig.repo.status();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(
      rig.doorHttp.next[state],
      isEmpty,
      reason: 'setup: both checks are at the door',
    );
    await one;
    await two;
    return (rig, rig.tunnel.rail);
  }

  const good = (after: Duration(seconds: 1), what: OneCall.ok);

  // Test 1
  test('an older check that fails after a newer good one is ignored', () async {
    await fast(() async {
      final (rig, rail) = await overlap([
        (after: const Duration(seconds: 4), what: OneCall.error),
        good,
      ]);
      expect(rail, AdminRail.direct, reason: 'older bad check ignored');
      final beforeDoor = rig.doorHttp.count(fetch);
      final beforeCloud = rig.cloudHttp.count(fetch);
      await rig.repo.fetch(0);
      expect(
        rig.doorHttp.count(fetch),
        beforeDoor + 1,
        reason: 'next fetch goes to door',
      );
      expect(rig.cloudHttp.count(fetch), beforeCloud, reason: 'no cloud call');
    });
  });

  // Test 2
  test(
    'an older check without an answer is ignored after a newer good one',
    () async {
      await fast(() async {
        final (rig, rail) = await overlap([lostCall, good]);
        expect(rail, AdminRail.direct, reason: 'older lost check ignored');
        final beforeDoor = rig.doorHttp.count(fetch);
        final beforeCloud = rig.cloudHttp.count(fetch);
        await rig.repo.fetch(0);
        expect(
          rig.doorHttp.count(fetch),
          beforeDoor + 1,
          reason: 'next fetch goes to door',
        );
        expect(
          rig.cloudHttp.count(fetch),
          beforeCloud,
          reason: 'no cloud call',
        );
      });
    },
  );

  // Test 3
  test(
    'guard: a newer check that fails after an older good one counts',
    () async {
      await fast(() async {
        final (rig, rail) = await overlap([
          good,
          (after: const Duration(seconds: 4), what: OneCall.error),
        ]);
        expect(rail, AdminRail.cloud, reason: 'newer bad check triggers cloud');
        expect(
          await road(rig),
          AdminRail.direct,
          reason: 'the next good check brings it back',
        );
      });
    },
  );
}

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

  /// Two failed fetches: the first stays direct, the second leaves.
  Future<void> leave(DoorRig rig) async {
    for (final want in [AdminRail.direct, AdminRail.cloud]) {
      rig.doorHttp.next[fetch] = [errorCall];
      rig.nowSec += 1;
      expect(
        await call(rig, fetch),
        isA<Err<Object?>>(),
        reason: 'setup: a failed call',
      );
      expect(rig.tunnel.rail, want, reason: 'setup: two failures to leave');
    }
  }

  /// The cloud until just before [s] seconds, the direct road just after.
  Future<void> cloudFor(DoorRig rig, int s) async {
    expect(await road(rig), AdminRail.cloud, reason: 'just left');
    rig.nowSec += s - 1;
    expect(await road(rig), AdminRail.cloud, reason: '${s - 1} s');
    rig.nowSec += 2;
    expect(await road(rig), AdminRail.direct, reason: '${s + 1} s');
  }

  /// Every check fails: the app leaves by a check.
  Future<void> leaveByChecks(DoorRig rig) async {
    rig.doorHttp.failing.add(state);
    expect(
      await road(rig),
      AdminRail.cloud,
      reason: 'setup: left by failed checks',
    );
    rig.doorHttp.failing.clear();
  }

  // 1
  test('the wait grows 30, 60, 120, 300 s and stays at 300', () async {
    await fast(() async {
      final rig = await direct();
      for (final s in [30, 60, 120, 300, 300]) {
        await leave(rig);
        await cloudFor(rig, s);
      }
    });
  });

  // 2
  for (final what in [fetch, send]) {
    test(
      '$what: a successful direct call sets the wait back to 30 s',
      () async {
        await fast(() async {
          final rig = await direct();
          await leave(rig);
          await cloudFor(rig, 30);
          await leave(rig);
          await cloudFor(rig, 60);
          expect(await call(rig, what), isA<Ok<Object?>>());
          await leave(rig);
          await cloudFor(rig, 30);
        });
      },
    );
  }

  // 3
  test('good checks do not set the wait back', () async {
    await fast(() async {
      final rig = await direct();
      await leave(rig);
      await cloudFor(rig, 30);
      for (var i = 0; i < 20; i++) {
        rig.nowSec += 5;
        expect(await road(rig), AdminRail.direct);
      }
      await leave(rig);
      await cloudFor(rig, 60);
    });
  });

  // 4
  test('left by failed checks: the next good check brings the direct road back, no wait', () async {
    await fast(() async {
      final rig = await direct();
      await leaveByChecks(rig);
      expect(await road(rig), AdminRail.direct, reason: 'no time passed');
    });
  });

  // 5
  test('leaving by failed checks is not a step', () async {
    await fast(() async {
      final rig = await direct();
      await leaveByChecks(rig);
      expect(await road(rig), AdminRail.direct);
      await leave(rig);
      await cloudFor(rig, 30);
      await leaveByChecks(rig);
      expect(await road(rig), AdminRail.direct);
      await leave(rig);
      await cloudFor(rig, 60);
    });
  });

  // 6
  test('one failed call and then failed checks: no wait', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[fetch] = [errorCall];
      expect(await call(rig, fetch), isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.direct);
      rig.nowSec += 5;
      await leaveByChecks(rig);
      expect(await road(rig), AdminRail.direct);
    });
  });

  // 7
  test('one single failed check stays direct', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[state] = [brokenCall];
      expect(await road(rig), AdminRail.direct);
      expect(
        rig.doorHttp.next[state],
        isEmpty,
        reason: 'setup: the check failed once',
      );
    });
  });

  // 8
  test('failed checks on the cloud count nothing', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.failing.add(state);
      for (var i = 0; i < 4; i++) {
        expect(await road(rig), AdminRail.cloud);
        rig.nowSec += 5;
      }
      rig.doorHttp.failing.clear();
      expect(await road(rig), AdminRail.direct);
      await leave(rig);
      await cloudFor(rig, 30);
    });
  });

  // 9
  test(
    'failed checks after the wait keep the cloud, the first good one ends it',
    () async {
      await fast(() async {
        final rig = await direct();
        await leave(rig);
        expect(await road(rig), AdminRail.cloud);
        rig.nowSec += 31;
        rig.doorHttp.failing.add(state);
        expect(await road(rig), AdminRail.cloud);
        expect(await road(rig), AdminRail.cloud);
        rig.doorHttp.failing.clear();
        expect(await road(rig), AdminRail.direct);
        await leave(rig);
        await cloudFor(rig, 60);
      });
    },
  );
}

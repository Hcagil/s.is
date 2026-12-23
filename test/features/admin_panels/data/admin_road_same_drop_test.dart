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

  // Helpers for this test file
  ScriptedCall broken(int s) =>
      (after: Duration(seconds: s), what: OneCall.broken);
  Future<void> wait(int s) => Future<void>.delayed(Duration(seconds: s));
  Future<void> failNow(DoorRig rig) async {
    rig.doorHttp.next[fetch] = [brokenCall];
    expect(
      await call(rig, fetch),
      isA<Err<Object?>>(),
      reason: 'setup: a failed call',
    );
  }

  // --------------------------------------------------------------------------
  // Test 1: three calls of one drop that fail count once
  test('three calls of one drop that fail count once', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[fetch] = [broken(4), broken(5)];
      rig.doorHttp.next[send] = [broken(6)];
      final a = call(rig, fetch);
      final b = call(rig, fetch);
      final c = call(rig, send);
      await wait(2);
      expect(
        rig.doorHttp.next[fetch],
        isEmpty,
        reason: 'setup: all three are at the door before one fails',
      );
      expect(
        rig.doorHttp.next[send],
        isEmpty,
        reason: 'setup: all three are at the door before one fails',
      );
      expect(await a, isA<Err<Object?>>());
      expect(await b, isA<Err<Object?>>());
      expect(await c, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.direct, reason: 'one drop');
      expect(await road(rig), AdminRail.direct);
      await goesDirect(rig, fetch, 'after the drop');
      await goesDirect(rig, send, 'after the drop');
    });
  });

  // Test 2: the drop counts as one: one more failure after it leaves
  test('the drop counts as one: one more failure after it leaves', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[fetch] = [broken(4), broken(5)];
      rig.doorHttp.next[send] = [broken(6)];
      final a = call(rig, fetch);
      final b = call(rig, fetch);
      final c = call(rig, send);
      await wait(2);
      expect(
        rig.doorHttp.next[fetch],
        isEmpty,
        reason: 'setup: all at the door',
      );
      expect(
        rig.doorHttp.next[send],
        isEmpty,
        reason: 'setup: all at the door',
      );
      expect(await a, isA<Err<Object?>>());
      expect(await b, isA<Err<Object?>>());
      expect(await c, isA<Err<Object?>>());
      expect(
        rig.tunnel.rail,
        AdminRail.direct,
        reason: 'the drop is one failure',
      );
      rig.nowSec += 5;
      await failNow(rig);
      expect(rig.tunnel.rail, AdminRail.cloud, reason: 'the second failure');
    });
  });

  // Test 3: a call of the drop that ends 20 s later is still the same drop
  test(
    'a call of the drop that ends 20 s later is still the same drop',
    () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.next[fetch] = [broken(3), broken(20)];
        final a = call(rig, fetch);
        final b = call(rig, fetch);
        await wait(1);
        expect(
          rig.doorHttp.next[fetch],
          isEmpty,
          reason: 'setup: both calls at the door',
        );
        expect(await a, isA<Err<Object?>>());
        rig.nowSec += 20;
        expect(await b, isA<Err<Object?>>());
        expect(rig.tunnel.rail, AdminRail.direct);
        expect(await road(rig), AdminRail.direct);
      });
    },
  );

  // Test 4: a call that starts after the first failure counts, also while the drop still runs
  test('a call that starts after the first failure counts, also while the drop still runs', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[fetch] = [broken(3), broken(20)];
      final a = call(rig, fetch);
      final b = call(rig, fetch);
      await wait(1);
      expect(
        rig.doorHttp.next[fetch],
        isEmpty,
        reason: 'setup: both calls at the door',
      );
      expect(await a, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.direct);
      rig.nowSec += 1;
      await failNow(rig);
      expect(rig.tunnel.rail, AdminRail.cloud);
      expect(await b, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.cloud);
      rig.nowSec += 29;
      expect(
        await road(rig),
        AdminRail.cloud,
        reason: 'the late one does not change the wait',
      );
      rig.nowSec += 2;
      expect(await road(rig), AdminRail.direct);
    });
  });

  // Test 5: a check that was running when a call failed is the same drop
  test(
    'a check that was running when a call failed is the same drop',
    () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.next[fetch] = [broken(2)];
        final a = call(rig, fetch);
        await wait(1);
        expect(
          rig.doorHttp.next[fetch],
          isEmpty,
          reason: 'setup: call at the door',
        );
        rig.doorHttp.next[state] = [broken(3)];
        final check = rig.repo.status();
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(
          rig.doorHttp.next[state],
          isEmpty,
          reason: 'setup: check at the door',
        );
        expect(await a, isA<Err<Object?>>());
        await check;
        expect(rig.tunnel.rail, AdminRail.direct);
        await goesDirect(rig, fetch, 'after the drop');
      });
    },
  );

  // Test 6: two sends in the queue: the second starts after the first failed and counts
  test('two sends in the queue: the second starts after the first failed and counts', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[send] = [broken(2), broken(2)];
      final a = call(rig, send);
      final b = call(rig, send);
      expect(await a, isA<Err<Object?>>());
      expect(await b, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.cloud);
    });
  });

  // Test 7: loop over 299 and 300 seconds
  for (final e in {299: AdminRail.cloud, 300: AdminRail.direct}.entries) {
    test(
      'a second failure ${e.key} s after the first: ${e.value.name}',
      () async {
        await fast(() async {
          final rig = await direct();
          await failNow(rig);
          expect(rig.tunnel.rail, AdminRail.direct);
          rig.nowSec += e.key;
          await failNow(rig);
          expect(rig.tunnel.rail, e.value);
        });
      },
    );
  }
}

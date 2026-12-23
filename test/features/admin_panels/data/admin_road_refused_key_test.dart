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

  /// Refuses the key in use; returns it.
  String refuseKey(DoorRig rig) {
    final old = rig.doorHttp.keys.last;
    expect(old, isNotEmpty, reason: 'setup: the door sees the key');
    rig.doorHttp.refusedKeys.add(old);
    return old;
  }

  Future<void> cloudFor(DoorRig rig, int s) async {
    expect(await road(rig), AdminRail.cloud, reason: 'just left');
    rig.nowSec += s - 1;
    expect(await road(rig), AdminRail.cloud, reason: '${s - 1} s');
    rig.nowSec += 2;
    expect(await road(rig), AdminRail.direct, reason: '${s + 1} s');
  }

  // 1
  for (final what in [fetch, send]) {
    test(
      '$what: the door says "not linked": the cloud at once, for 30 s',
      () async {
        await fast(() async {
          final rig = await direct();
          rig.doorHttp.noOwner = true;
          final err = await call(rig, what);
          expect(err, isA<Err<Object?>>(), reason: 'setup: the call failed');
          expect(rig.tunnel.rail, AdminRail.cloud, reason: 'cloud at once');
          rig.doorHttp.noOwner = false;
          await cloudFor(rig, 30);
        });
      },
    );
  }

  // 2
  test('a refused call that was already running when another failed leaves at once', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.next[fetch] = [
        (after: const Duration(seconds: 2), what: OneCall.broken),
        (after: const Duration(seconds: 6), what: OneCall.ok),
      ];
      rig.doorHttp.refusing[fetch] = (401, 'PGRST301');
      final a = call(rig, fetch);
      final b = call(rig, fetch);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(
        rig.doorHttp.next[fetch],
        isEmpty,
        reason: 'setup: both at the door',
      );
      expect(await a, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.direct, reason: 'an ordinary failure');
      expect(await b, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.cloud, reason: 'a refused key');
    });
  });

  // 3
  test(
    'two refused calls at once are one leave: 30 s, the next leave 60 s',
    () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.slow[fetch] = const Duration(seconds: 2);
        rig.doorHttp.refusing[fetch] = (401, 'PGRST301');
        final a = call(rig, fetch);
        final b = call(rig, fetch);
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(rig.doorHttp.count(fetch), 2, reason: 'setup: both at the door');
        expect(await a, isA<Err<Object?>>());
        expect(await b, isA<Err<Object?>>());
        expect(rig.tunnel.rail, AdminRail.cloud, reason: 'first leave');
        rig.doorHttp.slow.clear();
        rig.doorHttp.refusing.clear();
        await cloudFor(rig, 30);
        rig.doorHttp.refusing[fetch] = (401, 'PGRST301');
        final c = call(rig, fetch);
        expect(await c, isA<Err<Object?>>());
        expect(rig.tunnel.rail, AdminRail.cloud, reason: 'second leave');
        rig.doorHttp.refusing.clear();
        await cloudFor(rig, 60);
      });
    },
  );

  // 4
  test('a refused key is left alone during the wait and tried only a few times after it', () async {
    await fast(() async {
      final rig = await direct();
      refuseKey(rig);
      final err = await call(rig, fetch);
      expect(err, isA<Err<Object?>>(), reason: 'setup: call failed');
      expect(rig.tunnel.rail, AdminRail.cloud, reason: 'cloud at once');
      final doorCalls = rig.doorHttp.calls.length;
      for (var i = 0; i < 29; i++) {
        rig.nowSec += 1;
        expect(await road(rig), AdminRail.cloud);
      }
      expect(
        rig.doorHttp.calls.length,
        doorCalls,
        reason: 'no call with the refused key in the wait',
      );
      rig.nowSec += 2;
      expect(await road(rig), AdminRail.cloud, reason: 'still refused');
      expect(
        rig.doorHttp.calls.length,
        inInclusiveRange(doorCalls + 1, doorCalls + 3),
        reason: 'one check, not a loop',
      );
      final doorCalls2 = rig.doorHttp.calls.length;
      for (var i = 0; i < 59; i++) {
        rig.nowSec += 1;
        expect(await road(rig), AdminRail.cloud);
      }
      expect(
        rig.doorHttp.calls.length,
        doorCalls2,
        reason: 'left alone for the next step, 60 s',
      );
    });
  });

  // 5
  for (final what in [fetch, send]) {
    test('$what refused, then a new key: used after the next check', () async {
      await fast(() async {
        final rig = await direct();
        final old = refuseKey(rig);
        rig.cloudServes('tok-newer');
        final err = await call(rig, what);
        expect(err, isA<Err<Object?>>(), reason: 'setup: call failed');
        expect(rig.tunnel.rail, AdminRail.cloud, reason: 'cloud at once');
        expect(rig.doorHttp.keys.last, old, reason: 'still old key');
        rig.nowSec += 31;
        expect(await road(rig), AdminRail.direct, reason: 'the new key works');
        expect(rig.doorHttp.keys.last, 'tok-newer');
        final ok = await call(rig, what);
        expect(ok, isA<Ok<Object?>>());
        expect(rig.doorHttp.keys.last, 'tok-newer');
        expect(rig.cloudHttp.count(what), 0, reason: 'by the door');
      });
    });
  }

  // 6
  test(
    'a check sees the refused key: the new key is read and used at once',
    () async {
      await fast(() async {
        final rig = await direct();
        refuseKey(rig);
        rig.cloudServes('tok-newer');
        expect(await road(rig), AdminRail.direct);
        expect(rig.doorHttp.keys.last, 'tok-newer');
      });
    },
  );
}

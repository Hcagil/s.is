import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';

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

  const errors = <String, (int, String)>{
    '22023': (400, '22023'),
    'bad request': (400, 'XX000'),
    'server error': (500, 'XX000'),
    'token refused': (401, 'PGRST301'),
    'not allowed': (403, '42501'),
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

  Future<void> cloudFor300(DoorRig rig) async {
    expect(
      await road(rig),
      AdminRail.cloud,
      reason: 'the door works again, the wait holds',
    );
    rig.nowSec += 290;
    expect(await road(rig), AdminRail.cloud, reason: '290 s');
    rig.nowSec += 11;
    expect(await road(rig), AdminRail.direct, reason: '301 s');
  }

  // Test 1: errors on fetch or send or state leave direct road and trigger 300s wait
  for (final what in [fetch, send]) {
    for (final asked in [what, state]) {
      for (final e in errors.entries) {
        test(
          '$what: $asked refused with ${e.key}: the cloud for 300 s',
          () async {
            await fast(() async {
              final rig = await direct();
              rig.doorHttp.refusing[asked] = e.value;
              final cloudBefore = rig.cloudHttp.count(what);
              expect(await call(rig, what), isA<Err<Object?>>());
              expect(rig.tunnel.rail, AdminRail.cloud, reason: 'left at once');
              expect(
                rig.cloudHttp.count(what),
                cloudBefore,
                reason: 'not repeated by itself',
              );
              rig.doorHttp.refusing.clear();
              await cloudFor300(rig);
            });
          },
        );
      }
    }
  }

  // Test 2: no answer to fetch or send or state triggers 300s wait
  for (final what in [fetch, send]) {
    for (final asked in [what, state]) {
      test('$what: no answer to $asked: the cloud for 300 s', () async {
        await fast(() async {
          final rig = await direct();
          rig.doorHttp.silent.add(asked);
          final cloudBefore = rig.cloudHttp.count(what);
          expect(await call(rig, what), isA<Err<Object?>>());
          expect(rig.tunnel.rail, AdminRail.cloud, reason: 'left at once');
          expect(
            rig.cloudHttp.count(what),
            cloudBefore,
            reason: 'not repeated by itself',
          );
          rig.doorHttp.silent.clear();
          await cloudFor300(rig);
        });
      });
    }
  }

  // Test 3: rate limit does not change the road
  for (final what in [fetch, send]) {
    test('$what: the rate limit does not change the road', () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.refusing[what] = (400, 'RLMT1');
        expect(await call(rig, what), isA<Err<Object?>>());
        rig.doorHttp.refusing.clear();
        expect(rig.tunnel.rail, AdminRail.direct);
        expect(await road(rig), AdminRail.direct);
      });
    });
  }

  test('an error that arrives after forget does not start a wait', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.slow[fetch] = const Duration(seconds: 20);
      rig.doorHttp.refusing[fetch] = (500, 'XX000');
      final f = rig.repo.fetch(0);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(
        rig.doorHttp.count(fetch),
        1,
        reason: 'setup: the fetch is on its way',
      );
      await rig.repo.forget();
      await f;
      rig.doorHttp.refusing.clear();
      rig.doorHttp.slow.clear();
      await rig.saveKeys();
      expect(await road(rig), AdminRail.direct);
    });
  });

  test('an error of the old door does not leave the new one', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.slow[fetch] = const Duration(seconds: 20);
      rig.doorHttp.refusing[fetch] = (500, 'XX000');
      final f = rig.repo.fetch(0);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(
        rig.doorHttp.count(fetch),
        1,
        reason: 'setup: the fetch is on its way',
      );
      await rig.saveKeys(token: 'tok-newer');
      expect(
        await road(rig),
        AdminRail.direct,
        reason: 'the new door is in use',
      );
      expect(await f, isA<Err<Object?>>());
      expect(rig.tunnel.rail, AdminRail.direct);
      rig.doorHttp.refusing.clear();
      expect(await road(rig), AdminRail.direct);
    });
  });
}

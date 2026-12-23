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

  /// The cloud until just before [s] seconds, the direct road just after.
  Future<void> cloudFor(DoorRig rig, int s) async {
    expect(await road(rig), AdminRail.cloud, reason: 'just left');
    rig.nowSec += s - 1;
    expect(await road(rig), AdminRail.cloud, reason: '${s - 1} s');
    rig.nowSec += 2;
    expect(await road(rig), AdminRail.direct, reason: '${s + 1} s');
  }

  const refusals = <String, (int, String)>{
    '401': (401, 'PGRST301'),
    '403': (403, '42501'),
  };

  /// The door refuses one message: the cloud at once. The door is well again after it.
  Future<Result<Object?>> refusedSend(DoorRig rig, (int, String) how) async {
    expect(
      rig.tunnel.rail,
      AdminRail.direct,
      reason: 'setup: on the direct road',
    );
    final before = rig.doorHttp.count(send);
    rig.doorHttp.refusing[send] = how;
    final r = await call(rig, send);
    rig.doorHttp.refusing.clear();
    expect(
      rig.doorHttp.count(send),
      before + 1,
      reason: 'setup: it went to the door',
    );
    expect(
      rig.tunnel.rail,
      AdminRail.cloud,
      reason: 'a refused message leaves at once',
    );
    return r;
  }

  /// A good fetch that really went by the door.
  Future<void> goodCall(DoorRig rig, String what) async {
    final before = rig.doorHttp.count(what);
    expect(
      await call(rig, what),
      isA<Ok<Object?>>(),
      reason: 'setup: a good $what',
    );
    expect(rig.doorHttp.count(what), before + 1, reason: 'setup: by the door');
  }

  // 1
  for (final e in refusals.entries) {
    test(
      '${e.key}: a refused message is a network error for the sender, and the next one goes by the cloud',
      () async {
        await fast(() async {
          final rig = await direct();
          final r = await refusedSend(rig, e.value);
          expect(r, isA<Err<Object?>>());
          expect(
            (r as Err<Object?>).failure,
            isA<NetworkFailure>(),
            reason: 'a door is not the server',
          );
          final before = rig.cloudHttp.count(send);
          expect(await call(rig, send), isA<Ok<Object?>>());
          expect(rig.cloudHttp.count(send), before + 1);
        });
      },
    );

    test('${e.key}: a refused fetch is a network error', () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.refusing[fetch] = e.value;
        final r = await call(rig, fetch);
        expect(r, isA<Err<Object?>>());
        expect((r as Err<Object?>).failure, isA<NetworkFailure>());
      });
    });

    test(
      '${e.key}: refused messages climb 30, 60, 120, 300, 300 s, good fetches between them do not set them back',
      () async {
        await fast(() async {
          final rig = await direct();
          for (final s in [30, 60, 120, 300, 300]) {
            await refusedSend(rig, e.value);
            await cloudFor(rig, s);
            await goodCall(rig, fetch);
          }
        });
      },
    );

    test('${e.key}: a good message sets the wait back to 30 s', () async {
      await fast(() async {
        final rig = await direct();
        await refusedSend(rig, e.value);
        await cloudFor(rig, 30);
        await goodCall(rig, fetch);
        await refusedSend(rig, e.value);
        await cloudFor(rig, 60);
        await goodCall(rig, send);
        await refusedSend(rig, e.value);
        await cloudFor(rig, 30);
      });
    });
  }

  // 5
  test('the cloud itself says 403: that is "denied"', () async {
    await fast(() async {
      final rig = await direct();
      await refusedSend(rig, refusals['401']!);
      rig.cloudHttp.refusing[send] = (403, '42501');
      final r = await call(rig, send);
      expect(r, isA<Err<Object?>>());
      expect(
        (r as Err<Object?>).failure,
        isA<DeniedFailure>(),
        reason: 'the real server',
      );
    });
  });

  // 6
  test('lost calls: a good fetch still sets the wait back', () async {
    await fast(() async {
      final rig = await direct();

      Future<void> leaveByLost() async {
        for (final want in [AdminRail.direct, AdminRail.cloud]) {
          rig.doorHttp.next[fetch] = [brokenCall];
          rig.nowSec += 1;
          expect(await call(rig, fetch), isA<Err<Object?>>());
          expect(rig.tunnel.rail, want);
        }
      }

      await leaveByLost();
      await cloudFor(rig, 30);
      await leaveByLost();
      await cloudFor(rig, 60);
      await goodCall(rig, fetch);
      await leaveByLost();
      await cloudFor(rig, 30);
    });
  });
}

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

  test('A: computer age and gone flag', () async {
    await fast(() async {
      for (final value in [null, 0, 90, 91, '91', 91.5]) {
        final rig = await direct();
        rig.doorHttp.stateExtra = {'computer_age_s': value};
        await rig.repo.status();
        await rig.repo.status(); // second over direct road
        final r = await rig.repo.status();
        expect(r, isA<Ok<AdminStatus?>>());
        final status = (r as Ok<AdminStatus?>).value!;
        final expectedAge = value is int ? value : null;
        expect(status.computerAgeSec, expectedAge);
        expect(status.computerGone, value == 91);
      }
    });
  });

  test('B: missing field', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.stateExtra = {};
      await rig.repo.status();
      await rig.repo.status();
      final r = await rig.repo.status();
      expect(r, isA<Ok<AdminStatus?>>());
      final status = (r as Ok<AdminStatus?>).value!;
      expect(status.computerAgeSec, isNull);
      expect(status.computerGone, isFalse);
    });
  });

  test('C: cloud only', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.stateExtra = {'computer_age_s': 91};
      await rig.repo.status();
      await rig.repo.status();
      final r = await rig.repo.status();
      expect(r, isA<Ok<AdminStatus?>>());
      final status = (r as Ok<AdminStatus?>).value!;
      expect(status.computerAgeSec, isNull);
      expect(status.computerGone, isFalse);
    });
  });

  test('D: cloud status with no answer', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.silent.add(state);
      final before = rig.doorHttp.count(state);
      final sw = Stopwatch()..start();
      final r = await rig.repo.status();
      expect(r, isA<Ok<Object?>>());
      expect(rig.doorHttp.count(state), greaterThan(before));
      expect(rig.tunnel.rail, AdminRail.direct);
      expect(sw.elapsedMilliseconds, inInclusiveRange(90, 170));
      final fetchResult = await rig.repo.fetch(0);
      expect(fetchResult, isA<Ok>());
      expect(rig.doorHttp.count(fetch), 1);
      expect(rig.cloudHttp.count(fetch), 0);
    });
  });

  test('E: cloud wait not cut at 10 s', () async {
    await fast(() async {
      final rig = DoorRig();
      await rig.saveKeys();
      rig.cloudHttp.silent.add(state);
      final sw = Stopwatch()..start();
      await rig.repo.status();
      expect(sw.elapsedMilliseconds, greaterThan(250));
      expect(rig.doorHttp.count(state), 0);
    });
  });

  test('F: refused direct proofs', () async {
    await fast(() async {
      for (var caseNum = 1; caseNum <= 5; caseNum++) {
        final rig = await direct();
        rig.cloudHttp.silent.add(state);
        switch (caseNum) {
          case 1:
            rig.doorHttp.epoch = 8;
            break;
          case 2:
            rig.doorHttp.phonePub = pubHex(9);
            break;
          case 3:
            rig.doorHttp.computerPub = pubHex(9);
            break;
          case 4:
            rig.nowSec += 1000000;
            break;
          case 5:
            await rig.saveKeys(pinned: false);
            break;
        }
        final doorFetch = rig.doorHttp.count(fetch);
        final asked = rig.doorHttp.calls.length;
        await rig.repo.status();
        expect(
          rig.tunnel.rail,
          AdminRail.cloud,
          reason: 'case $caseNum: the road status() names',
        );
        await rig.repo.fetch(0);
        await rig.repo.send({'kind': 'x'});
        expect(
          rig.doorHttp.calls.skip(asked).where((c) => c != state),
          isEmpty,
          reason: 'case $caseNum: nothing read or sent on the computer',
        );
        expect(
          rig.tunnel.rail,
          AdminRail.cloud,
          reason: 'case $caseNum: rail is cloud',
        );
        expect(
          rig.tunnel.client,
          isNull,
          reason: 'case $caseNum: client is null',
        );
        expect(
          rig.doorHttp.count(fetch),
          doorFetch,
          reason: 'case $caseNum: fetch count unchanged',
        );
      }
    });
  });
}

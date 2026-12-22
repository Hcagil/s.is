import 'dart:async';

import 'package:fake_async/fake_async.dart';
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

  Future<void> stall(DoorRig rig) async {
    rig.doorHttp.silent.add(fetch);
    expect(
      await rig.repo.fetch(0),
      isA<Err<Object?>>(),
      reason: 'the direct fetch timed out',
    );
    rig.doorHttp.silent.clear();
  }

  test('a cloud status error does not end the 300 s wait', () async {
    await fast(() async {
      final rig = await direct();
      await stall(rig);
      expect(
        await road(rig),
        AdminRail.cloud,
        reason: 'setup: the wait has started',
      );
      rig.cloudHttp.failing.add('admin_view_state');
      expect(
        await rig.repo.status(),
        isA<Err<Object?>>(),
        reason: 'setup: the cloud status failed',
      );
      rig.cloudHttp.failing.clear();
      rig.nowSec += 60;
      expect(
        await road(rig),
        AdminRail.cloud,
        reason: 'the wait survives a cloud error',
      );
      rig.nowSec += 230;
      expect(
        await road(rig),
        AdminRail.cloud,
        reason: '290 s after the timeout',
      );
      rig.nowSec += 11;
      expect(
        await road(rig),
        AdminRail.direct,
        reason: 'the wait is over after 300 s',
      );
    });
  });

  test('a cloud status error leaves the direct road at once', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.failing.add('admin_view_state');
      await rig.repo.status();
      expect(rig.tunnel.rail, AdminRail.cloud);
      expect(rig.tunnel.client, isNull);
      rig.cloudHttp.failing.clear();
      expect(
        await road(rig),
        AdminRail.direct,
        reason: 'no fetch timed out, so there is no wait',
      );
    });
  });

  test('guard: forget ends the wait', () async {
    await fast(() async {
      final rig = await direct();
      await stall(rig);
      expect(await road(rig), AdminRail.cloud);
      await rig.repo.forget();
      await rig.saveKeys();
      expect(await road(rig), AdminRail.direct);
    });
  });
}

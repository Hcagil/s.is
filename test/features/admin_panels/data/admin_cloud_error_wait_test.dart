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

  /// Two direct fetches in a row time out: the first stays direct, the second leaves.
  Future<void> stall(DoorRig rig) async {
    rig.doorHttp.silent.add(fetch);
    expect(
      await rig.repo.fetch(0),
      isA<Err<Object?>>(),
      reason: 'the first fetch timed out',
    );
    expect(
      rig.tunnel.rail,
      AdminRail.direct,
      reason: 'one failure stays direct',
    );
    rig.nowSec += 5;
    expect(
      await rig.repo.fetch(0),
      isA<Err<Object?>>(),
      reason: 'the second fetch timed out',
    );
    rig.doorHttp.silent.clear();
  }

  test('a cloud status error does not end the 30 s wait', () async {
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
      rig.nowSec += 10;
      expect(
        await road(rig),
        AdminRail.cloud,
        reason: 'the wait survives a cloud error',
      );
      rig.nowSec += 19;
      expect(
        await road(rig),
        AdminRail.cloud,
        reason: '29 s after the second timeout',
      );
      rig.nowSec += 2;
      expect(
        await road(rig),
        AdminRail.direct,
        reason: 'the wait is over after 30 s',
      );
    });
  });

  test('a cloud status error keeps the proven direct road', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.failing.add('admin_view_state');
      await rig.repo.status();
      expect(rig.tunnel.rail, AdminRail.direct);
      expect(rig.tunnel.client, isNotNull);
      final atDoor = rig.doorHttp.count(fetch);
      final atCloud = rig.cloudHttp.count(fetch);
      expect(await rig.repo.fetch(0), isA<Ok<Object?>>());
      expect(rig.doorHttp.count(fetch), atDoor + 1);
      expect(rig.cloudHttp.count(fetch), atCloud);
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

  test(
    'a phone that is refused by the cloud (denied) has no wait left',
    () async {
      await fast(() async {
        final rig = await direct();
        await stall(rig);
        expect(await road(rig), AdminRail.cloud, reason: 'setup: the wait');
        rig.cloudHttp.refusing['admin_view_state'] = (403, '42501');
        expect(await rig.repo.status(), isA<Err<Object?>>());
        rig.cloudHttp.refusing.clear();
        expect(await road(rig), AdminRail.direct);
      });
    },
  );

  test('a phone without its key has no wait left', () async {
    await fast(() async {
      final rig = await direct();
      await stall(rig);
      expect(await road(rig), AdminRail.cloud, reason: 'setup: the wait');
      await rig.store.delete();
      await rig.repo.status();
      await rig.saveKeys();
      expect(await road(rig), AdminRail.direct);
    });
  });

  test('a server that knows no owner here ends the wait', () async {
    await fast(() async {
      final rig = await direct();
      await stall(rig);
      expect(await road(rig), AdminRail.cloud, reason: 'setup: the wait');
      rig.cloudHttp.noOwner = true;
      final r = await rig.repo.status();
      expect((r as Ok<AdminStatus?>).value, isNull, reason: 'setup: no status');
      rig.cloudHttp.noOwner = false;
      expect(await road(rig), AdminRail.direct);
    });
  });
}

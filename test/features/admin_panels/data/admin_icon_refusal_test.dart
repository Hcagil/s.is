import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_road_http.dart';

/// Runs [body] with timers 100× faster (see the original test for details).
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

  /// Helper that verifies the remembered link is forgotten.
  Future<void> expectLinkForgotten(DoorRig rig) async {
    rig.cloudHttp.refusing.clear();
    rig.cloudHttp.slow.clear();
    rig.cloudHttp.silent.add(state);
    final probes = rig.doorHttp.count(state);
    try {
      await rig.repo.status().timeout(const Duration(seconds: 25));
    } on TimeoutException catch (_) {}
    expect(
      rig.doorHttp.count(state),
      probes,
      reason: 'no direct try without a remembered link',
    );
  }

  test('1: 401 PGRST301 refusal', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.refusing[state] = (401, 'PGRST301');
      await rig.repo.status();
      expect(rig.tunnel.rail, AdminRail.cloud);
      expect(rig.tunnel.client, isNull);
      await expectLinkForgotten(rig);
    });
  });

  test('2: 403 42501 refusal', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.refusing[state] = (403, '42501');
      await rig.repo.status();
      expect(rig.tunnel.rail, AdminRail.cloud);
      expect(rig.tunnel.client, isNull);
      await expectLinkForgotten(rig);
    });
  });

  test('3: refusal after 10‑s wait ends the direct road', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.slow[state] = const Duration(seconds: 15);
      rig.cloudHttp.refusing[state] = (403, '42501');
      await rig.repo.status(); // answer over direct road after 10 s
      await Future<void>.delayed(const Duration(seconds: 10));
      await expectLinkForgotten(rig);
      expect(rig.tunnel.rail, AdminRail.cloud);
    });
  });

  test('4: 503 XX000 refusal', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.refusing[state] = (503, 'XX000');
      await rig.repo.status();
      expect(rig.tunnel.rail, AdminRail.direct);
      final atDoor = rig.doorHttp.count(fetch);
      expect(await rig.repo.fetch(0), isA<Ok<Object?>>());
      expect(rig.doorHttp.count(fetch), atDoor + 1);
    });
  });

  test('5: 429 XX000 refusal', () async {
    await fast(() async {
      final rig = await direct();
      rig.cloudHttp.refusing[state] = (429, 'XX000');
      await rig.repo.status();
      expect(rig.tunnel.rail, AdminRail.direct);
      final atDoor = rig.doorHttp.count(fetch);
      expect(await rig.repo.fetch(0), isA<Ok<Object?>>());
      expect(rig.doorHttp.count(fetch), atDoor + 1);
    });
  });

  test(
    '7: a door check that was overtaken writes nothing, not even the age',
    () async {
      await fast(() async {
        final rig = await direct();
        Future<void> check() async {
          await rig.tunnel.choose(
            const AdminStatus(AdminLinkPhase.linked, epoch: 7),
            rereadEndpoint: () async {},
          );
        }

        final before = rig.doorHttp.count(state);
        rig.doorHttp.next[state] = [lateCall(const Duration(seconds: 3))];
        final older = check();
        await Future<void>.delayed(const Duration(seconds: 1));
        rig.doorHttp.stateExtra = {'computer_age_s': 0};
        await check();
        expect(rig.tunnel.computerAgeSec, 0, reason: 'setup: the newer check');
        rig.doorHttp.stateExtra = {'computer_age_s': 91};
        await older;
        expect(
          rig.doorHttp.count(state),
          before + 2,
          reason: 'both reached the door',
        );
        expect(rig.tunnel.computerAgeSec, 0);
      });
    },
  );

  test('6: sign‑out forgets remembered link while a send hangs', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.silent.add('admin_view_send');
      rig.cloudHttp.silent.add('admin_view_send');
      unawaited(rig.repo.send({'kind': 'x'}).then((_) {}));
      await Future<void>.delayed(const Duration(seconds: 1));
      unawaited(rig.repo.forget());
      await expectLinkForgotten(rig);
    });
  });
}

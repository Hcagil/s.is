import 'dart:async';
import 'dart:convert';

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

  Future<void> signIn(DoorRig rig) => rig.cloudClient.auth.recoverSession(
    jsonEncode({
      'access_token': 'old-token',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'old-refresh',
      'user': {
        'id': '00000000-0000-0000-0000-000000000001',
        'app_metadata': {},
        'user_metadata': {},
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00Z',
      },
    }),
  );

  test('an expired sign‑in is renewed once and the good second answer keeps the link', () async {
    await fast(() async {
      final rig = await direct();
      await signIn(rig);
      rig.cloudHttp.refusedBearers.add('Bearer old-token');
      final asked = rig.cloudHttp.count(state);
      await rig.repo.status();
      expect(rig.cloudHttp.count('token'), 1);
      expect(rig.cloudHttp.count(state), asked + 2,
          reason: 'asked, refused, asked again');
      // the link is remembered: with our server silent the computer is tried
      rig.cloudHttp.silent.add(state);
      final probes = rig.doorHttp.count(state);
      await rig.repo.status();
      expect(rig.doorHttp.count(state), greaterThan(probes));
      expect(rig.tunnel.rail, AdminRail.direct);
    });
  });

  test('refused again after the renewal forgets the link', () async {
    await fast(() async {
      final rig = await direct();
      await signIn(rig);
      rig.cloudHttp.refusedBearers.add('Bearer old-token');
      rig.cloudHttp.refusedBearers.add('Bearer renewed-token');
      final asked = rig.cloudHttp.count(state);
      await rig.repo.status();
      expect(rig.cloudHttp.count('token'), 1);
      expect(rig.tunnel.rail, AdminRail.cloud);
      await expectLinkForgotten(rig);
    });
  });
}

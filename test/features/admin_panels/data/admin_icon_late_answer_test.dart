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

  test('a held old answer after a newer refusal brings no link back', () async {
    await fast(() async {
      final rig = await direct();
      // Held, but inside the 10 s the phone waits for our server.
      rig.cloudHttp.next[state] = [lateCall(const Duration(seconds: 5))];
      final older = rig.repo.status(); // held on the cloud
      await Future<void>.delayed(const Duration(seconds: 1));
      rig.cloudHttp.refusing[state] = (403, '42501');
      await rig.repo.status(); // newer call, refused
      expect(rig.tunnel.rail, AdminRail.cloud, reason: 'setup: refused');
      rig.cloudHttp.refusing.clear(); // the held call must now answer "linked"
      await Future<void>.delayed(const Duration(seconds: 20));
      await older;
      expect(
        rig.cloudHttp.count(state),
        3,
        reason: 'setup: setup call, held call, refused call',
      );
      await expectLinkForgotten(rig);
    });
  });
}

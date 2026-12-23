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

  Future<void> dropped(DoorRig rig) async {
    expect(rig.tunnel.rail, AdminRail.cloud, reason: 'at once');
    expect(rig.tunnel.client, isNull);
    final door = rig.doorHttp.calls.length;
    await rig.repo.send({'kind': 'talk', 'text': 'x', 'conv': 'c:1'});
    await Future<void>.delayed(const Duration(seconds: 30));
    expect(
      rig.doorHttp.calls.length,
      door,
      reason: 'nothing more goes to the door',
    );
    expect(rig.tunnel.rail, AdminRail.cloud);
  }

  final ends = <String, Future<void> Function(DoorRig)>{
    'an unlink or a wipe': (rig) => rig.repo.forget(),
    'a denied answer': (rig) async {
      rig.cloudHttp.refusing[state] = (403, '42501');
      expect(
        await rig.repo.status(),
        isA<Err<Object?>>(),
        reason: 'setup: denied',
      );
    },
  };

  for (final e in ends.entries) {
    test('${e.key} on a healthy direct road', () async {
      await fast(() async {
        final rig = await direct();
        await e.value(rig);
        await dropped(rig);
      });
    });

    test('${e.key} after one failed direct call', () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.next[fetch] = [errorCall];
        expect(await rig.repo.fetch(0), isA<Err<Object?>>(), reason: 'setup');
        await e.value(rig);
        await dropped(rig);
      });
    });

    test('${e.key} while a direct fetch is on its way', () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.next[fetch] = [
          (after: const Duration(seconds: 20), what: OneCall.error),
        ];
        final f = rig.repo.fetch(0);
        await Future<void>.delayed(const Duration(seconds: 2));
        expect(rig.doorHttp.next[fetch], isEmpty, reason: 'setup: on its way');
        await e.value(rig);
        await dropped(rig);
        await f;
      });
    });

    test('${e.key} while a check of the door is late', () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.next[state] = [
          (after: const Duration(seconds: 4), what: OneCall.ok),
        ];
        final check = rig.repo.status();
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(rig.doorHttp.next[state], isEmpty, reason: 'setup: on its way');
        await e.value(rig);
        await check;
        await dropped(rig);
      });
    });
  }
}

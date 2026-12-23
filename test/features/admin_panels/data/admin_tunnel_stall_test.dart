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

  test(
    'after two direct fetch timeouts the next passes use the cloud for 30 s, '
    'then direct may be chosen again',
    () async {
      await fast(() async {
        final rig = await direct();
        await stall(rig);
        expect(await road(rig), AdminRail.cloud);
        rig.nowSec += 29;
        expect(await road(rig), AdminRail.cloud);
        rig.nowSec += 2;
        expect(await road(rig), AdminRail.direct);
      });
    },
  );

  test('a direct fetch without an answer ends at 60 s, not before', () {
    fakeAsync((a) {
      final rig = DoorRig();
      unawaited(rig.saveKeys());
      a.flushMicrotasks();
      unawaited(rig.repo.status());
      a.flushMicrotasks();
      expect(rig.tunnel.rail, AdminRail.direct, reason: 'setup: direct road');
      rig.doorHttp.silent.add(fetch);
      Result<Object?>? r;
      unawaited(rig.repo.fetch(0).then((v) => r = v));
      a.flushMicrotasks();
      a.elapse(const Duration(milliseconds: 59900));
      expect(r, isNull);
      a.elapse(const Duration(milliseconds: 200));
      expect(r, isA<Err<Object?>>());
    });
  });

  test(
    'two other errors of the direct fetch leave the direct road too',
    () async {
      await fast(() async {
        final rig = await direct();
        rig.doorHttp.failing.add(fetch);
        expect(await rig.repo.fetch(0), isA<Err<Object?>>());
        expect(
          rig.tunnel.rail,
          AdminRail.direct,
          reason: 'one failure stays direct',
        );
        rig.nowSec += 5;
        expect(await rig.repo.fetch(0), isA<Err<Object?>>());
        rig.doorHttp.failing.clear();
        expect(
          await road(rig),
          AdminRail.cloud,
        ); // any error counts, not only a time-out
      });
    },
  );

  test('two send timeouts leave the direct road too', () async {
    await fast(() async {
      final rig = await direct();
      rig.doorHttp.silent.add(send);
      expect(await rig.repo.send({'kind': 'resync'}), isA<Err<Object?>>());
      expect(
        rig.tunnel.rail,
        AdminRail.direct,
        reason: 'one failure stays direct',
      );
      rig.nowSec += 5;
      expect(await rig.repo.send({'kind': 'resync'}), isA<Err<Object?>>());
      expect(
        rig.doorHttp.count(send),
        2,
        reason: 'both sends went to the door',
      );
      rig.doorHttp.silent.clear();
      expect(await road(rig), AdminRail.cloud); // a send counts like a fetch
    });
  });

  test('reset clears the wait', () async {
    await fast(() async {
      final rig = await direct();
      await stall(rig);
      expect(await road(rig), AdminRail.cloud);
      await rig.tunnel.reset();
      expect(await road(rig), AdminRail.direct);
    });
  });

  test('a new endpoint token clears the wait', () async {
    await fast(() async {
      final rig = await direct();
      await stall(rig);
      expect(await road(rig), AdminRail.cloud);
      await rig.saveKeys(token: 'tok-newer');
      expect(await road(rig), AdminRail.direct);
    });
  });
}

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  const fetch = 'admin_view_fetch';
  const send = 'admin_view_send';

  T done<T>(FakeAsync a, Future<T> f) {
    T? v;
    var ok = false;
    unawaited(
      f.then((x) {
        v = x;
        ok = true;
      }),
    );
    a.flushMicrotasks();
    expect(ok, isTrue, reason: 'finished');
    return v as T;
  }

  void ran(FakeAsync a, Future<void> f) {
    var ok = false;
    unawaited(f.then((_) => ok = true));
    a.flushMicrotasks();
    expect(ok, isTrue, reason: 'finished');
  }

  void pass(FakeAsync a, DoorRig rig, int seconds) {
    rig.nowSec += seconds;
    a.elapse(Duration(seconds: seconds));
  }

  AdminRail road(FakeAsync a, DoorRig rig) {
    done(a, rig.repo.status());
    return rig.tunnel.rail;
  }

  DoorRig direct(FakeAsync a) {
    final rig = DoorRig();
    ran(a, rig.saveKeys());
    expect(road(a, rig), AdminRail.direct, reason: 'setup: direct road');
    return rig;
  }

  void stall(FakeAsync a, DoorRig rig) {
    rig.doorHttp.silent.add(fetch);
    Result<Object?>? r;
    unawaited(rig.repo.fetch(0).then((v) => r = v));
    a.flushMicrotasks();
    pass(a, rig, 61);
    expect(r, isA<Err<Object?>>(), reason: 'the direct fetch timed out');
    rig.doorHttp.silent.clear();
  }

  test('after a direct fetch timeout the next passes use the cloud for 300 s, then direct may be chosen again', () {
    fakeAsync((a) {
      final rig = direct(a);
      stall(a, rig);
      expect(road(a, rig), AdminRail.cloud);
      pass(a, rig, 290);
      expect(road(a, rig), AdminRail.cloud);
      pass(a, rig, 11);
      expect(road(a, rig), AdminRail.direct);
    });
  });

  test('a direct fetch without an answer ends at 60 s, not before', () {
    fakeAsync((a) {
      final rig = direct(a);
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

  test('another error of the direct fetch does not leave the direct road', () {
    fakeAsync((a) {
      final rig = direct(a);
      rig.doorHttp.failing.add(fetch);
      expect(done(a, rig.repo.fetch(0)), isA<Err<List<AdminRow>>>());
      rig.doorHttp.failing.clear();
      expect(road(a, rig), AdminRail.direct);
    });
  });

  test('a send timeout does not leave the direct road', () {
    fakeAsync((a) {
      final rig = direct(a);
      rig.doorHttp.silent.add(send);
      Result<Object?>? r;
      unawaited(rig.repo.send({'kind': 'resync'}).then((v) => r = v));
      a.flushMicrotasks();
      expect(rig.doorHttp.count(send), 1, reason: 'the send went to the door');
      pass(a, rig, 31);
      expect(r, isA<Err<Object?>>());
      rig.doorHttp.silent.clear();
      expect(road(a, rig), AdminRail.direct);
    });
  });

  test('reset clears the wait', () {
    fakeAsync((a) {
      final rig = direct(a);
      stall(a, rig);
      expect(road(a, rig), AdminRail.cloud);
      ran(a, rig.tunnel.reset());
      expect(road(a, rig), AdminRail.direct);
    });
  });

  test('a new endpoint token clears the wait', () {
    fakeAsync((a) {
      final rig = direct(a);
      stall(a, rig);
      expect(road(a, rig), AdminRail.cloud);
      ran(a, rig.saveKeys(token: 'tok-newer'));
      expect(road(a, rig), AdminRail.direct);
    });
  });
}

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_door_rig.dart';

typedef Op = ({
  String name,
  String rpc,
  void Function(DoorRig rig, FakeAsync a) prepare,
  Future<Result<Object?>> Function(DoorRig rig) run,
});

String code = '';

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
  expect(ok, isTrue, reason: 'setup call finished');
  return v as T;
}

void askCode(DoorRig rig, FakeAsync a) {
  expect(done(a, rig.cloud.startLink()), isA<Ok<AdminStatus>>());
  final st = done(a, rig.cloud.status()) as Ok<AdminStatus?>;
  expect(st.value!.phase, AdminLinkPhase.confirm);
  code = st.value!.code!;
}

void linked(DoorRig rig, FakeAsync a) {
  askCode(rig, a);
  expect(done(a, rig.cloud.confirmLink(code)), isA<Ok<AdminStatus>>());
}

final List<Op> ops = [
  (
    name: 'startLink',
    rpc: 'admin_view_set_phone_key',
    prepare: (rig, a) {},
    run: (rig) => rig.cloud.startLink(),
  ),
  (
    name: 'confirmLink',
    rpc: 'admin_view_state',
    prepare: askCode,
    run: (rig) => rig.cloud.confirmLink(code),
  ),
  (
    name: 'status',
    rpc: 'admin_view_state',
    prepare: linked,
    run: (rig) => rig.cloud.status(),
  ),
  (
    name: 'send',
    rpc: 'admin_view_send',
    prepare: linked,
    run: (rig) => rig.cloud.send({'kind': 'resync'}),
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(() => RustLib.dispose());

  for (final op in ops) {
    group(op.name, () {
      test(
        'no answer: still waiting at 29.9 s, a failure at 30.1 s',
        () => fakeAsync((a) {
          final rig = DoorRig();
          op.prepare(rig, a);
          rig.cloudHttp.silent.add(op.rpc);
          final before = rig.cloudHttp.count(op.rpc);
          Result<Object?>? r;
          unawaited(op.run(rig).then((v) => r = v));
          a.flushMicrotasks();
          expect(
            rig.cloudHttp.count(op.rpc),
            before + 1,
            reason: 'the call left',
          );
          a.elapse(const Duration(milliseconds: 29900));
          expect(r, isNull);
          a.elapse(const Duration(milliseconds: 200));
          expect(r, isA<Err<Object?>>());
        }),
      );

      test(
        'an answer after 29 s counts',
        () => fakeAsync((a) {
          final rig = DoorRig();
          op.prepare(rig, a);
          rig.cloudHttp.slow[op.rpc] = const Duration(seconds: 29);
          Result<Object?>? r;
          unawaited(op.run(rig).then((v) => r = v));
          // confirmLink makes several calls; each may take its 29 s.
          a.elapse(const Duration(seconds: 150));
          a.flushMicrotasks();
          expect(r, isA<Ok<Object?>>());
        }),
      );

      test(
        'an answer after 31 s is a failure',
        () => fakeAsync((a) {
          final rig = DoorRig();
          op.prepare(rig, a);
          rig.cloudHttp.slow[op.rpc] = const Duration(seconds: 31);
          Result<Object?>? r;
          unawaited(op.run(rig).then((v) => r = v));
          a.elapse(const Duration(seconds: 32));
          expect(r, isA<Err<Object?>>());
        }),
      );
    });
  }

  test(
    'the endpoint read ends within 30 s',
    () => fakeAsync((a) {
      final rig = DoorRig();
      linked(rig, a);
      rig.cloudHttp.silent.add('admin_view_endpoint');
      var ended = false;
      unawaited(
        rig.cloud.refreshEndpoint(force: true).then((_) => ended = true),
      );
      a.flushMicrotasks();
      a.elapse(const Duration(milliseconds: 29900));
      expect(ended, isFalse);
      a.elapse(const Duration(milliseconds: 200));
      expect(ended, isTrue);
    }),
  );

  test(
    'the cloud fetch ends at 180 s, not before',
    () => fakeAsync((a) {
      final rig = DoorRig();
      linked(rig, a);
      rig.cloudHttp.silent.add('admin_view_fetch');
      Result<Object?>? r;
      unawaited(rig.cloud.fetch(0).then((v) => r = v));
      a.flushMicrotasks();
      a.elapse(const Duration(milliseconds: 179900));
      expect(r, isNull);
      a.elapse(const Duration(milliseconds: 200));
      expect(r, isA<Err<Object?>>());
    }),
  );
}

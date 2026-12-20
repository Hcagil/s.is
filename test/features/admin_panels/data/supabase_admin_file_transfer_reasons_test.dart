import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

import '../../../support/admin_transfer_rig.dart';

void main() {
  late Rig rig;

  setUp(() {
    rig = Rig()..init();
    RustLib.initMock(api: rig.rust);
  });

  tearDown(() {
    RustLib.dispose();
    rig.dispose();
  });

  group('receive failure reasons', () {
    test('bridgeUid null -> NotAllowedFailure no_bridge_uid', () async {
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: null);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect((err.failure as NotAllowedFailure).reason, 'no_bridge_uid');
      expect(rig.requests, isEmpty);
    });

    test('pointer under different uid -> NotAllowedFailure bad_path', () async {
      final r = await rig.transfer.receive(
        rig.pointer(uid: '33333333-3333-4333-8333-333333333333'),
        bridgeUid: bridgeUid,
      );
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect((err.failure as NotAllowedFailure).reason, 'bad_path');
      expect(rig.requests, isEmpty);
    });

    test('status 404 -> NetworkFailure http_404', () async {
      rig.status = 404;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NetworkFailure>());
      expect((err.failure as NetworkFailure).reason, 'http_404');
    });

    test('status 409 -> NetworkFailure http_409', () async {
      rig.status = 409;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NetworkFailure>());
      expect((err.failure as NetworkFailure).reason, 'http_409');
    });

    test('bodyLen too big -> NotAllowedFailure size', () async {
      rig.bodyLen = adminFileCsize(100) + 1;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect((err.failure as NotAllowedFailure).reason, 'size');
    });

    test('bodyLen too small -> NotAllowedFailure size', () async {
      rig.bodyLen = adminFileCsize(100) - 1;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect((err.failure as NotAllowedFailure).reason, 'size');
    });

    test('endless body -> NotAllowedFailure size', () async {
      rig.endless = true;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect((err.failure as NotAllowedFailure).reason, 'size');
    });

    test(
      'DecryptMode.throwAfterPartial -> NotAllowedFailure decrypt',
      () async {
        rig.rust.mode = DecryptMode.throwAfterPartial;
        final r = await rig.transfer.receive(
          rig.pointer(),
          bridgeUid: bridgeUid,
        );
        expect(r, isA<Err>());
        final err = r as Err;
        expect(err.failure, isA<NotAllowedFailure>());
        expect((err.failure as NotAllowedFailure).reason, 'decrypt');
        expect(rig.files(rig.inDir), isEmpty);
        expect(rig.files(rig.tmpDir), isEmpty);
      },
    );

    test('DecryptMode.wrongSize -> NotAllowedFailure size', () async {
      rig.rust.mode = DecryptMode.wrongSize;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect((err.failure as NotAllowedFailure).reason, 'size');
      expect(rig.files(rig.inDir), isEmpty);
      expect(rig.files(rig.tmpDir), isEmpty);
    });

    test('expired pointer -> NetworkFailure expired', () async {
      final expired = rig.pointer(uid: bridgeUid, hex: 'ab' * 16);
      final expPtr = AdminFilePointer(
        dir: expired.dir,
        path: expired.path,
        key: expired.key,
        size: expired.size,
        csize: expired.csize,
        digest: expired.digest,
        name: expired.name,
        mime: expired.mime,
        exp: 1,
      );
      final r = await rig.transfer.receive(expPtr, bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NetworkFailure>());
      expect((err.failure as NetworkFailure).reason, 'expired');
      expect(rig.requests, isEmpty);
    });

    test('ok case still returns Ok', () async {
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Ok<String>>());
    });
  });
}

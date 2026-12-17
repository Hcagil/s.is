import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/data/failures.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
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

  group('receive', () {
    test('R1 ok', () async {
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Ok<String>>());
      final value = (r as Ok<String>).value;
      expect(value.startsWith(rig.inDir.path), isTrue);
      expect(File(value).existsSync(), isTrue);
      expect(rig.rust.decryptDst.single.endsWith('.part'), isTrue);
      expect(rig.rust.decryptDst.single.startsWith(rig.tmpDir.path), isTrue);
      expect(rig.rust.inListingAtDecrypt.single.isEmpty, isTrue);
      expect(rig.files(rig.tmpDir).any((p) => p.endsWith('.part')), isFalse);
      expect(rig.events, ['remove:${rig.pointer().path}']);
    });

    test('R2 throwAfterPartial', () async {
      rig.rust.mode = DecryptMode.throwAfterPartial;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.files(rig.inDir), isEmpty);
      expect(rig.events, isEmpty);
    });

    test('R3 wrongSize', () async {
      rig.rust.mode = DecryptMode.wrongSize;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.files(rig.inDir), isEmpty);
      expect(rig.events, isEmpty);
    });

    test('R4 wrong uid', () async {
      final r = await rig.transfer.receive(
        rig.pointer(uid: '33333333-3333-4333-8333-333333333333'),
        bridgeUid: bridgeUid,
      );
      expect(r, isA<Err>());
      expect(rig.requests, isEmpty);
      expect(rig.rust.decryptDst, isEmpty);
    });

    test('R5 same uid', () async {
      final r = await rig.transfer.receive(
        rig.pointer(uid: ownUid),
        bridgeUid: ownUid,
      );
      expect(r, isA<Err>());
      expect(rig.requests, isEmpty);
    });

    test('R6 bodyLen too big', () async {
      rig.bodyLen = adminFileCsize(100) + 1;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.events, isEmpty);
      expect(rig.files(rig.inDir), isEmpty);
      expect(rig.rust.decryptDst, isEmpty);
    });

    test('R6b endless body is cut off past csize', () async {
      rig.endless = true;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.events, isEmpty);
      expect(rig.rust.decryptDst, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('R7 bodyLen too small', () async {
      rig.bodyLen = adminFileCsize(100) - 1;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.rust.decryptDst, isEmpty);
      expect(rig.events, isEmpty);
    });

    test('R8 status 404', () async {
      rig.status = 404;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.events, isEmpty);
      expect(rig.rust.decryptDst, isEmpty);
    });

    test('R8 status 409', () async {
      rig.status = 409;
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: bridgeUid);
      expect(r, isA<Err>());
      expect(rig.events, isEmpty);
      expect(rig.rust.decryptDst, isEmpty);
    });

    test('R9 null bridgeUid', () async {
      final r = await rig.transfer.receive(rig.pointer(), bridgeUid: null);
      expect(r, isA<Err>());
      expect(rig.requests, isEmpty);
    });
  });

  group('upload', () {
    test('U1 ok', () async {
      final src = File('${rig.tmp.path}/src.bin')
        ..writeAsBytesSync(List<int>.filled(100, 0));
      final r = await rig.transfer.upload(
        srcPath: src.path,
        name: 'src.bin',
        mime: 'application/octet-stream',
      );
      expect(r, isA<Ok<AdminFilePointer>>());
      final ptr = (r as Ok<AdminFilePointer>).value;
      expect(ptr.path, matches(RegExp('^$ownUid/[0-9a-f]{32}\$')));
      expect(ptr.size, 100);
      expect(ptr.csize, adminFileCsize(100));
      expect(rig.requests.single, startsWith('POST '));
      expect(rig.requests.single, endsWith('/object/admin-files/${ptr.path}'));
    });

    test('U2 duplicate upload', () async {
      final src = File('${rig.tmp.path}/src.bin')
        ..writeAsBytesSync(List<int>.filled(100, 0));
      final r1 = await rig.transfer.upload(
        srcPath: src.path,
        name: 'src.bin',
        mime: 'application/octet-stream',
      );
      final r2 = await rig.transfer.upload(
        srcPath: src.path,
        name: 'src.bin',
        mime: 'application/octet-stream',
      );
      final p1 = (r1 as Ok<AdminFilePointer>).value;
      final p2 = (r2 as Ok<AdminFilePointer>).value;
      expect(p1.path, isNot(equals(p2.path)));
      expect(p1.key, isNot(equals(p2.key)));
    });

    test('U3 conflict', () async {
      rig.status = 409;
      final src = File('${rig.tmp.path}/src.bin')
        ..writeAsBytesSync(List<int>.filled(100, 0));
      final r = await rig.transfer.upload(
        srcPath: src.path,
        name: 'src.bin',
        mime: 'application/octet-stream',
      );
      expect(r, isA<Err>());
      expect(rig.files(rig.tmpDir), isEmpty);
    });

    test('U4 missing file', () async {
      final r = await rig.transfer.upload(
        srcPath: '${rig.tmpDir.path}/nope-secret-name.bin',
        name: 'nope-secret-name.bin',
        mime: 'application/octet-stream',
      );
      expect(r, isA<Err>());
      final err = r as Err;
      expect(err.failure, isA<NotAllowedFailure>());
      expect(err.failure.toString(), isNot(contains('nope-secret-name')));
      expect(rig.requests, isEmpty);
    });
  });
}

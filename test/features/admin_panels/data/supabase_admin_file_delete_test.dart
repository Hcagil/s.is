import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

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

  test('deleteFile on a path that does not exist completes', () async {
    final path = '${rig.tmp.path}/nope-gone.bin';
    expect(File(path).existsSync(), isFalse);
    await expectLater(rig.transfer.deleteFile(path), completes);
  });

  test('deleteFile on a directory fails with SessionStoreFailure', () async {
    final dir = Directory('${rig.tmp.path}/adir');
    dir.createSync();
    expect(dir.existsSync(), isTrue);
    await expectLater(
      rig.transfer.deleteFile(dir.path),
      throwsA(isA<SessionStoreFailure>()),
    );
    expect(dir.existsSync(), isTrue);
  });

  test('deleteFile on an existing file deletes it', () async {
    final file = File('${rig.tmp.path}/x.bin');
    file.writeAsBytesSync([1, 2, 3]);
    expect(file.existsSync(), isTrue);
    await rig.transfer.deleteFile(file.path);
    expect(file.existsSync(), isFalse);
  });
}

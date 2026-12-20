import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_file_transfer.dart';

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

  test('deleteFile on a directory inside admin_files fails with SessionStoreFailure', () async {
    final adminDir = Directory('${rig.tmp.path}/admin_files')
      ..createSync(recursive: true);
    final dir = Directory('${adminDir.path}/adir')..createSync();
    expect(dir.existsSync(), isTrue);
    await expectLater(
      rig.transfer.deleteFile(dir.path),
      throwsA(isA<SessionStoreFailure>()),
    );
    expect(dir.existsSync(), isTrue);
  });

  test(
    'deleteFile on an existing file inside admin_files deletes it',
    () async {
      final adminDir = Directory('${rig.tmp.path}/admin_files')
        ..createSync(recursive: true);
      final file = File('${adminDir.path}/in/x.bin')
        ..createSync(recursive: true);
      file.writeAsBytesSync([1, 2, 3]);
      expect(file.existsSync(), isTrue);
      await rig.transfer.deleteFile(file.path);
      expect(file.existsSync(), isFalse);
    },
  );

  test(
    'a file outside admin_files and the picker folder is not deleted',
    () async {
      final file = File('${rig.tmp.path}/outside.bin')
        ..writeAsBytesSync([1, 2, 3]);
      expect(file.existsSync(), isTrue);
      await expectLater(rig.transfer.deleteFile(file.path), completes);
      expect(file.existsSync(), isTrue);
    },
  );

  test('a path with .. is refused', () async {
    final adminDir = Directory('${rig.tmp.path}/admin_files')
      ..createSync(recursive: true);
    final target = File('${rig.tmp.path}/outside2.bin')
      ..writeAsBytesSync([1, 2, 3]);

    // Path that resolves outside admin_files
    final pathOutside = '${adminDir.path}/in/../../outside2.bin';
    await expectLater(rig.transfer.deleteFile(pathOutside), completes);
    expect(target.existsSync(), isTrue);

    // Path that resolves inside admin_files but uses .. to navigate
    Directory('${adminDir.path}/in').createSync(recursive: true);
    final insideFile = File('${adminDir.path}/k.bin')
      ..writeAsBytesSync([4, 5, 6]);
    final pathInside = '${adminDir.path}/in/../k.bin';
    await expectLater(rig.transfer.deleteFile(pathInside), completes);
    expect(insideFile.existsSync(), isTrue);
  });

  test('a symlink inside admin_files that points outside is refused', () async {
    final adminDir = Directory('${rig.tmp.path}/admin_files')
      ..createSync(recursive: true);
    final target = File('${rig.tmp.path}/target.bin')
      ..writeAsBytesSync([1, 2, 3]);
    final link = Link('${adminDir.path}/in/link.bin');
    link.createSync(target.path, recursive: true);

    await rig.transfer.deleteFile(link.path);
    expect(target.existsSync(), isTrue);
    expect(link.existsSync(), isTrue);
  });

  test('a file in the picker copy folder is deleted', () async {
    final pick = Directory('${rig.tmp.path}/docs')..createSync();
    final t2 = SupabaseAdminFileTransfer(
      FakeSupabase(<String>[]),
      root: () async => rig.tmp,
      pickerRoot: () async => pick,
    );

    final fileInPicker = File('${pick.path}/files/up.bin')
      ..createSync(recursive: true);
    fileInPicker.writeAsBytesSync([1, 2, 3]);
    expect(fileInPicker.existsSync(), isTrue);
    await t2.deleteFile(fileInPicker.path);
    expect(fileInPicker.existsSync(), isFalse);

    final fileNotInPicker = File('${pick.path}/up2.bin')
      ..writeAsBytesSync([4, 5, 6]);
    expect(fileNotInPicker.existsSync(), isTrue);
    await t2.deleteFile(fileNotInPicker.path);
    expect(fileNotInPicker.existsSync(), isTrue);
  });
}

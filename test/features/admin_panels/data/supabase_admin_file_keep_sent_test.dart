import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/admin_transfer_rig.dart';

List<String> _left(Directory d) => d.existsSync()
    ? d.listSync(recursive: true).map((e) => e.path).toList()
    : <String>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Rig rig;
  late Directory pickerDir;

  setUp(() async {
    rig = Rig()..init();
    pickerDir = Directory('${rig.picker.path}/files')
      ..createSync(recursive: true);
  });

  tearDown(() async {
    // restore permissions if changed
    if (pickerDir.existsSync()) {
      await Process.run('chmod', ['755', pickerDir.path]);
      pickerDir.deleteSync(recursive: true);
    }
    rig.dispose();
  });

  test('K1: keepSent copies file and deletes picker file', () async {
    final srcFile = File('${pickerDir.path}/file.bin');
    await srcFile.writeAsBytes([1, 2, 3, 4]);

    final result = await rig.transfer.keepSent(srcFile.path);

    expect(result, isA<Ok<String>>());
    final sentPath = (result as Ok<String>).value;
    expect(sentPath.startsWith('${rig.tmp.path}/admin_files/sent/'), isTrue);

    final sentFile = File(sentPath);
    expect(sentFile.existsSync(), isTrue);
    expect(await sentFile.readAsBytes(), [1, 2, 3, 4]);

    expect(srcFile.existsSync(), isFalse);
  });

  test('K2: keepSent fails when source file does not exist', () async {
    final nonExistent = '${pickerDir.path}/nope.bin';

    final result = await rig.transfer.keepSent(nonExistent);

    expect(result, isA<Err<String>>());
    final sentDir = Directory('${rig.tmp.path}/admin_files/sent');
    expect(_left(sentDir), isEmpty);
  });

  test('K3: keepSent fails when picker file cannot be deleted', () async {
    final srcFile = File('${pickerDir.path}/file.bin');
    await srcFile.writeAsBytes([1, 2, 3, 4]);

    // make directory read-only so file deletion fails
    await Process.run('chmod', ['555', pickerDir.path]);

    final result = await rig.transfer.keepSent(srcFile.path);

    expect(result, isA<Err<String>>());

    final sentDir = Directory('${rig.tmp.path}/admin_files/sent');
    expect(_left(sentDir), isEmpty);

    // picker file should still exist
    expect(srcFile.existsSync(), isTrue);
  });

  test('K4: wipe removes sent files after successful keepSent', () async {
    final srcFile = File('${pickerDir.path}/file.bin');
    await srcFile.writeAsBytes([1, 2, 3, 4]);

    final keepResult = await rig.transfer.keepSent(srcFile.path);
    expect(keepResult, isA<Ok<String>>());
    final sentPath = (keepResult as Ok<String>).value;
    expect(File(sentPath).existsSync(), isTrue);

    await rig.transfer.wipe();

    final sentDir = Directory('${rig.tmp.path}/admin_files/sent');
    expect(_left(sentDir), isEmpty);
    expect(File(sentPath).existsSync(), isFalse);
  });
}

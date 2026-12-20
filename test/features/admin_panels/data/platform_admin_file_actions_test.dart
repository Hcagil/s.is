import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/platform_admin_file_actions.dart';

late Directory dir;
final actions = PlatformAdminFileActions();

Future<String> write(String name, List<int> bytes) async {
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(bytes);
  return f.path;
}

void main() {
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sis_read_');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('R1 a UTF-8 text file is read back exactly', () async {
    final bytes = utf8.encode('Merhaba dünya\n- madde\n**kalın**');
    final path = await write('utf8.txt', bytes);
    final result = await actions.readText(path);
    expect(result, 'Merhaba dünya\n- madde\n**kalın**');
  });

  test('R2 a file over 2 MB is refused', () async {
    final bytes = List<int>.filled(3 * 1024 * 1024, 0x61);
    final path = await write('big.txt', bytes);
    final result = await actions.readText(path);
    expect(result, isNull);
  });

  test('R3 a 1 MB file is read', () async {
    final bytes = List<int>.filled(1024 * 1024, 0x61);
    final path = await write('just_under.txt', bytes);
    final result = await actions.readText(path);
    expect(result, isNotNull);
    expect(result!.length, 1024 * 1024);
  });

  test('R4 invalid UTF-8 is refused', () async {
    final bytes = [0x41, 0xff, 0xfe, 0x42];
    final path = await write('invalid_utf8.txt', bytes);
    final result = await actions.readText(path);
    expect(result, isNull);
  });

  test('R5 a NUL byte is refused', () async {
    final bytes = [0x41, 0x00, 0x42];
    final path = await write('nul_byte.txt', bytes);
    final result = await actions.readText(path);
    expect(result, isNull);
  });

  test('R6 a missing file gives null, no throw', () async {
    final result = await actions.readText('${dir.path}/nope.txt');
    expect(result, isNull);
  });
}

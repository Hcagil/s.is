import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

Map<String, Object?> good([Map<String, Object?> over = const {}]) {
  return {
    'kind': 'file',
    'v': 1,
    'dir': 'down',
    'path': '22222222-2222-4222-8222-222222222222/' + 'ab' * 16,
    'key': base64Encode(List.filled(32, 5)),
    'size': 100,
    'csize': adminFileCsize(100),
    'digest': 'a' * 64,
    'name': 'f.bin',
    'mime': 'text/plain',
    'exp': 1000000000,
    ...over,
  };
}

void rejects(String name, Map<String, Object?> over) {
  test('rejects $name', () {
    final j = good(over);
    expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
  });
}

void main() {
  test('base parses', () {
    final j = good();
    final ptr = AdminFilePointer.tryParse(j, AdminFileDir.down);
    expect(ptr, isNotNull);
    expect(ptr!.dir, equals(AdminFileDir.down));
  });

  // Path rules
  rejects('non-uuid prefix',
      {'path': 'not-a-uuid/' + 'ab' * 16});
  rejects('uppercase hex part',
      {'path': '22222222-2222-4222-8222-222222222222/' + 'AB' * 16});
  rejects('31-char hex part',
      {'path': '22222222-2222-4222-8222-222222222222/' + 'ab' * 15 + 'a'});
  rejects('non-hex chars in hex part',
      {'path': '22222222-2222-4222-8222-222222222222/' + 'zz' * 16});

  // Size and csize rules
  rejects('negative size',
      {'size': -1, 'csize': adminFileCsize(-1)});
  rejects('wrong csize',
      {'csize': adminFileCsize(100) + 1});

  // Digest rule
  rejects('digest 63 hex',
      {'digest': 'a' * 63});

  // Key rule
  rejects('key 31 bytes',
      {'key': base64Encode(List.filled(31, 5))});

  // Version rule
  rejects('v 2',
      {'v': 2});

  // Dir rule
  rejects('dir up',
      {'dir': 'up'});

  // Exp rule
  rejects('exp as string',
      {'exp': '5'});

  // Mime rule
  rejects('mime 256 chars',
      {'mime': 'a' * 256});
  test('mime 255 chars', () {
    final j = good({'mime': 'a' * 255});
    expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNotNull);
  });

  // Name rule
  rejects('name 256 chars',
      {'name': 'a' * 256});
  test('name 255 chars', () {
    final j = good({'name': 'a' * 255});
    expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNotNull);
  });
}

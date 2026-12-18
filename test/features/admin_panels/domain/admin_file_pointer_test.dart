import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';

Map<String, Object?> validJson({int size = 5}) {
  final keyBytes = List<int>.generate(32, (i) => i);
  final key = base64Encode(keyBytes);
  final digest = List.filled(32, 'ab').join('');
  final path =
      'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb/0123456789abcdef0123456789abcdef';
  return {
    'kind': 'file',
    'v': 1,
    'dir': 'down',
    'path': path,
    'key': key,
    'size': size,
    'csize': adminFileCsize(size),
    'digest': digest,
    'name': 'a.pdf',
    'mime': 'application/pdf',
    'exp': 4102444800,
  };
}

void main() {
  group('AdminFilePointer', () {
    test('validJson parses', () {
      final j = validJson();
      final ptr = AdminFilePointer.tryParse(j, AdminFileDir.down);
      expect(ptr, isNotNull);
      expect(ptr!.keyBytes, isNotNull);
      expect(ptr.keyBytes!.length, 32);
      expect(ptr.size, 5);
      expect(ptr.csize, 21);
    });

    test('version 2 -> null and isNewerVersion true', () {
      final j = validJson();
      j['v'] = 2;
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
      expect(AdminFilePointer.isNewerVersion(j), isTrue);
    });

    test('version 1 -> isNewerVersion false', () {
      final j = validJson();
      j['v'] = 1;
      expect(AdminFilePointer.isNewerVersion(j), isFalse);
    });

    test('missing v -> null', () {
      final j = validJson();
      j.remove('v');
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('dir mismatch -> null', () {
      final j = validJson();
      j['dir'] = 'up';
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('csize mismatch -> null', () {
      final j = validJson();
      j['csize'] = (j['csize']! as int) + 1;
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('size 65536 with correct csize -> not null', () {
      final j = validJson(size: 65536);
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNotNull);
    });

    test('size 65536 with csize 65568 -> null', () {
      final j = validJson(size: 65536);
      j['csize'] = 65568;
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('key 31 bytes -> null', () {
      final j = validJson();
      final keyBytes = List<int>.generate(31, (i) => i);
      j['key'] = base64Encode(keyBytes);
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('key 33 bytes -> null', () {
      final j = validJson();
      final keyBytes = List<int>.generate(33, (i) => i);
      j['key'] = base64Encode(keyBytes);
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('key not base64 -> null', () {
      final j = validJson();
      j['key'] = '!!!';
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('digest uppercase -> null', () {
      final j = validJson();
      j['digest'] = List.filled(32, 'AB').join('');
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('digest 63 chars -> null', () {
      final j = validJson();
      j['digest'] = 'ab' * 31 + 'a';
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('name empty -> null', () {
      final j = validJson();
      j['name'] = '';
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('name 256 chars -> null', () {
      final j = validJson();
      j['name'] = 'a' * 256;
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('name 255 chars -> not null', () {
      final j = validJson();
      j['name'] = 'a' * 255;
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNotNull);
    });

    test('missing required fields -> null', () {
      final requiredKeys = [
        'path',
        'key',
        'size',
        'csize',
        'digest',
        'name',
        'mime',
        'exp',
      ];
      for (final key in requiredKeys) {
        final j = validJson();
        j.remove(key);
        expect(
          AdminFilePointer.tryParse(j, AdminFileDir.down),
          isNull,
          reason: 'missing $key',
        );
      }
    });

    test('exp as String -> null', () {
      final j = validJson();
      j['exp'] = '4102444800';
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('size negative -> null', () {
      final j = validJson();
      j['size'] = -1;
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('size 26214401 -> null', () {
      final j = validJson(size: 26214401);
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNull);
    });

    test('size 26214400 -> not null', () {
      final j = validJson(size: 26214400);
      expect(AdminFilePointer.tryParse(j, AdminFileDir.down), isNotNull);
    });

    test('unknown extra field ignored', () {
      final j = validJson();
      j['zzz'] = 1;
      final ptr = AdminFilePointer.tryParse(j, AdminFileDir.down);
      expect(ptr, isNotNull);
    });

    test('toJson round trip', () {
      final j = validJson();
      final ptr = AdminFilePointer.tryParse(j, AdminFileDir.down)!;
      final round = AdminFilePointer.tryParse(ptr.toJson(), ptr.dir);
      expect(round, isNotNull);
      expect(round!.path, ptr.path);
      expect(round.key, ptr.key);
      expect(round.size, ptr.size);
      expect(round.csize, ptr.csize);
      expect(round.digest, ptr.digest);
      expect(round.name, ptr.name);
      expect(round.mime, ptr.mime);
      expect(round.exp, ptr.exp);
    });
  });

  group('AdminFileEntry', () {
    test('up entry without pointer serialises without ptr', () {
      final entry = AdminFileEntry(
        id: '1',
        dir: AdminFileDir.up,
        name: 'a',
        size: 5,
        state: AdminFileState.sending,
        at: 0,
      );
      final json = entry.toJson();
      expect(json.containsKey('ptr'), isFalse);
      final round = AdminFileEntry.fromJson(json);
      expect(round, isNotNull);
      expect(round!.id, entry.id);
      expect(round.dir, entry.dir);
      expect(round.name, entry.name);
      expect(round.size, entry.size);
      expect(round.state, AdminFileState.failed);
      expect(round.at, entry.at);
    });

    test('down entry with pointer serialises with ptr', () {
      final ptr = AdminFilePointer.tryParse(validJson(), AdminFileDir.down)!;
      final entry = AdminFileEntry(
        id: '2',
        dir: AdminFileDir.down,
        name: 'a',
        size: 5,
        state: AdminFileState.receiving,
        at: 0,
        pointer: ptr,
      );
      final json = entry.toJson();
      expect(json.containsKey('ptr'), isTrue);
      final round = AdminFileEntry.fromJson(json);
      expect(round, isNotNull);
      expect(round!.pointer, isNotNull);
      expect(round.pointer!.path, ptr.path);
    });

    test('up entry with state sending becomes failed on fromJson', () {
      final entry = AdminFileEntry(
        id: '3',
        dir: AdminFileDir.up,
        name: 'a',
        size: 5,
        state: AdminFileState.sending,
        at: 0,
      );
      final json = entry.toJson();
      final round = AdminFileEntry.fromJson(json);
      expect(round, isNotNull);
      expect(round!.state, AdminFileState.failed);
    });

    test('up entry built WITH pointer still no ptr key', () {
      final ptr = AdminFilePointer.tryParse(validJson(), AdminFileDir.down)!;
      final entry = AdminFileEntry(
        id: '4',
        dir: AdminFileDir.up,
        name: 'a',
        size: 5,
        state: AdminFileState.sending,
        at: 0,
        pointer: ptr,
      );
      final json = entry.toJson();
      expect(json.containsKey('ptr'), isFalse);
    });

    test('fromJson of {} or missing id returns null', () {
      expect(AdminFileEntry.fromJson({}), isNull);
      expect(AdminFileEntry.fromJson({'id': '1'}), isNull);
    });

    test('copyWith(clearPointer:true) gives pointer null', () {
      final ptr = AdminFilePointer.tryParse(validJson(), AdminFileDir.down)!;
      final entry = AdminFileEntry(
        id: '5',
        dir: AdminFileDir.up,
        name: 'a',
        size: 5,
        state: AdminFileState.sending,
        at: 0,
        pointer: ptr,
      );
      final copy = entry.copyWith(clearPointer: true);
      expect(copy.pointer, isNull);
    });

    test('copyWith(state:ready, localPath:/x) keeps id and sets fields', () {
      final entry = AdminFileEntry(
        id: '6',
        dir: AdminFileDir.up,
        name: 'a',
        size: 5,
        state: AdminFileState.sending,
        at: 0,
      );
      final copy = entry.copyWith(state: AdminFileState.ready, localPath: '/x');
      expect(copy.id, entry.id);
      expect(copy.state, AdminFileState.ready);
      expect(copy.localPath, '/x');
    });
  });
}

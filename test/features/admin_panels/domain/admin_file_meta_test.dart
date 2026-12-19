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

AdminFileMeta metaOf(Map<String, Object?> extra) {
  final p = AdminFilePointer.tryParse({
    ...validJson(),
    ...extra,
  }, AdminFileDir.down);
  expect(p, isNotNull);
  return p!.meta;
}

void main() {
  group('meta parse', () {
    test('G1 all valid', () {
      final meta = metaOf({
        'media': 'video',
        'w': 1920,
        'h': 1080,
        'durationMs': 41000,
        'caption': 'Hello',
        'fileId': 'abc123',
      });
      expect(meta.media, 'video');
      expect(meta.w, 1920);
      expect(meta.h, 1080);
      expect(meta.durationMs, 41000);
      expect(meta.caption, 'Hello');
      expect(meta.fileId, 'abc123');
    });

    test('G2 media', () {
      final valid = ['image', 'audio', 'file'];
      for (final m in valid) {
        final meta = metaOf({'media': m});
        expect(meta.media, m, reason: 'media=$m');
      }
      final invalid = ['gif', 1];
      for (final m in invalid) {
        final meta = metaOf({'media': m});
        expect(meta.media, isNull, reason: 'media=$m');
      }
    });

    test('G3 w', () {
      final valid = [1, 65535];
      for (final w in valid) {
        final meta = metaOf({'w': w});
        expect(meta.w, w, reason: 'w=$w');
      }
      final invalid = [0, 65536, '10', 10.5];
      for (final w in invalid) {
        final meta = metaOf({'w': w});
        expect(meta.w, isNull, reason: 'w=$w');
      }
    });

    test('G4 h', () {
      final valid = [1, 65535];
      for (final h in valid) {
        final meta = metaOf({'h': h});
        expect(meta.h, h, reason: 'h=$h');
      }
      final invalid = [0, 65536];
      for (final h in invalid) {
        final meta = metaOf({'h': h});
        expect(meta.h, isNull, reason: 'h=$h');
      }
    });

    test('G5 durationMs', () {
      final valid = [0, 86400000];
      for (final d in valid) {
        final meta = metaOf({'durationMs': d});
        expect(meta.durationMs, d, reason: 'durationMs=$d');
      }
      final invalid = [-1, 86400001, '5', 1.5];
      for (final d in invalid) {
        final meta = metaOf({'durationMs': d});
        expect(meta.durationMs, isNull, reason: 'durationMs=$d');
      }
    });

    test('G6 caption', () {
      final valid = ['a' * 2000];
      for (final c in valid) {
        final meta = metaOf({'caption': c});
        expect(meta.caption, c, reason: 'caption length=${c.length}');
      }
      final invalid = ['a' * 2001, '', 5];
      for (final c in invalid) {
        final meta = metaOf({'caption': c});
        expect(meta.caption, isNull, reason: 'caption=$c');
      }
    });

    test('G7 fileId', () {
      final valid = ['f' * 32, '0'];
      for (final f in valid) {
        final meta = metaOf({'fileId': f});
        expect(meta.fileId, f, reason: 'fileId=$f');
      }
      final invalid = ['f' * 33, 'ABC', 'xyz', '', 12];
      for (final f in invalid) {
        final meta = metaOf({'fileId': f});
        expect(meta.fileId, isNull, reason: 'fileId=$f');
      }
    });

    test('G8 no meta keys', () {
      final meta = metaOf({});
      expect(meta.isEmpty, isTrue);
      expect(meta.media, isNull);
      expect(meta.w, isNull);
      expect(meta.h, isNull);
      expect(meta.durationMs, isNull);
      expect(meta.caption, isNull);
      expect(meta.fileId, isNull);
    });
  });

  group('toJson', () {
    test('J1 pointer with no meta keys', () {
      final ptr = AdminFilePointer.tryParse(validJson(), AdminFileDir.down)!;
      final json = ptr.toJson();
      expect(json.containsKey('media'), isFalse);
      expect(json.containsKey('w'), isFalse);
      expect(json.containsKey('h'), isFalse);
      expect(json.containsKey('durationMs'), isFalse);
      expect(json.containsKey('caption'), isFalse);
      expect(json.containsKey('fileId'), isFalse);
    });

    test('J2 pointer with only caption', () {
      final ptr = AdminFilePointer.tryParse({
        ...validJson(),
        'caption': 'Hi',
      }, AdminFileDir.down)!;
      final json = ptr.toJson();
      expect(json['caption'], 'Hi');
      expect(json.containsKey('media'), isFalse);
      expect(json.containsKey('w'), isFalse);
      expect(json.containsKey('h'), isFalse);
      expect(json.containsKey('durationMs'), isFalse);
      expect(json.containsKey('fileId'), isFalse);
    });

    test('J3 round trip', () {
      final ptr = AdminFilePointer.tryParse({
        ...validJson(),
        'media': 'video',
        'w': 1920,
        'h': 1080,
        'durationMs': 41000,
        'caption': 'Hello',
        'fileId': 'abc123',
      }, AdminFileDir.down)!;
      final round = AdminFilePointer.tryParse(ptr.toJson(), AdminFileDir.down);
      expect(round, isNotNull);
      final meta = round!.meta;
      expect(meta.media, 'video');
      expect(meta.w, 1920);
      expect(meta.h, 1080);
      expect(meta.durationMs, 41000);
      expect(meta.caption, 'Hello');
      expect(meta.fileId, 'abc123');
    });

    test('J4 entry with meta null', () {
      final entry = AdminFileEntry(
        id: 'e1',
        dir: AdminFileDir.down,
        name: 'a',
        size: 5,
        state: AdminFileState.ready,
        at: 0,
        meta: null,
      );
      final json = entry.toJson();
      expect(json.containsKey('meta'), isFalse);
    });

    test('J5 entry with meta AdminFileMeta() empty', () {
      final entry = AdminFileEntry(
        id: 'e2',
        dir: AdminFileDir.down,
        name: 'a',
        size: 5,
        state: AdminFileState.ready,
        at: 0,
        meta: AdminFileMeta(),
      );
      final json = entry.toJson();
      expect(json.containsKey('meta'), isFalse);
    });

    test('J6 entry with meta caption and media', () {
      final meta = AdminFileMeta(caption: 'Hi', media: 'file');
      final entry = AdminFileEntry(
        id: 'e3',
        dir: AdminFileDir.down,
        name: 'a',
        size: 5,
        state: AdminFileState.ready,
        at: 0,
        meta: meta,
      );
      final json = entry.toJson();
      expect(json.containsKey('meta'), isTrue);
      final round = AdminFileEntry.fromJson(json);
      expect(round, isNotNull);
      expect(round!.meta, isNotNull);
      expect(round.meta!.caption, 'Hi');
      expect(round.meta!.media, 'file');
    });
  });
}

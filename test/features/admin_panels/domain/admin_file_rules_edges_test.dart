import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';

void main() {
  test('uuid last char', () {
    const base = '12345678-1234-1234-1234-123456789ab';
    final okChars = ['0', '9', 'a', 'f'];
    final badChars = ['/', ':', '`', 'g', 'G', 'A'];
    for (final c in okChars) {
      expect(adminFileUuidOk('$base$c'), isTrue,
          reason: '$base$c');
    }
    for (final c in badChars) {
      expect(adminFileUuidOk('$base$c'), isFalse,
          reason: '$base$c');
    }
  });

  test('displayName kept or removed', () {
    final pairs = <String, String>{
      'a b': 'a b',
      'a\u007fb': 'ab',
      'a\u001fb': 'ab',
      'a\u0080b': 'ab',
      'a\u009fb': 'ab',
      'a b': 'a b',
      'a b': 'a b',
      'a‪b': 'ab',
      'a‮b': 'ab',
      'a b': 'a b',
      'a⁥b': 'a⁥b',
      'a⁦b': 'ab',
      'a⁩b': 'ab',
      'a⁪b': 'a⁪b',
    };
    for (final entry in pairs.entries) {
      expect(adminFileDisplayName(entry.key), entry.value,
          reason: entry.key);
    }
  });

  test('displayName byte cut', () {
    final a255 = 'a' * 255;
    final a256 = 'a' * 256;
    final a253e = 'a' * 253 + 'é';
    final a254e = 'a' * 254 + 'é';
    final a252g = 'a' * 252 + '😀';
    final a251g = 'a' * 251 + '😀';
    final pairs = <String, String>{
      a255: a255,
      a256: a255,
      a253e: a253e,
      a254e: 'a' * 254,
      a252g: 'a' * 252,
      a251g: a251g,
    };
    for (final entry in pairs.entries) {
      expect(adminFileDisplayName(entry.key), entry.value,
          reason: entry.key);
    }
  });

  test('extension', () {
    final pairs = <String, String>{
      'a.abcdefgh': '.abcdefgh',
      'a.abcdefghi': '',
      'a.0': '.0',
      'a.9': '.9',
      'a.a': '.a',
      'a.z': '.z',
      'a.:': '',
      'a./': '',
      'a.`': '',
      'a.{': '',
      'a.@': '',
      'a.A': '.a',
      'a.Z': '.z',
      'a.': '',
    };
    for (final entry in pairs.entries) {
      expect(adminFileExtension(entry.key), entry.value,
          reason: entry.key);
    }
  });
}

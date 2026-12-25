import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';

Uint8List unhex(String s) {
  final bytes = <int>[];
  for (var i = 0; i < s.length; i += 2) {
    final byte = int.parse(s.substring(i, i + 2), radix: 16);
    bytes.add(byte);
  }
  return Uint8List.fromList(bytes);
}

BackupRowBinding binding({
  String? owner,
  int? version,
  String? chat,
  String? message,
  String? sender,
  Uint8List? hash,
  BackupRowKind kind = BackupRowKind.message,
  String actor = backupNoActor,
}) {
  final v = jsonDecode(
    File('rust/testdata/backup_vectors.json').readAsStringSync(),
  );
  return BackupRowBinding(
    owner: owner ?? v['row']['owner'],
    version: version ?? v['row']['version'],
    chat: chat ?? v['row']['chat'],
    message: message ?? v['row']['message'],
    sender: sender ?? v['row']['sender'],
    kind: kind,
    actor: actor,
    hash: hash ?? unhex(v['row']['hash_hex']),
  );
}

void main() {
  final cipher = RustBackupCipher();
  final vectors = jsonDecode(
    File('rust/testdata/backup_vectors.json').readAsStringSync(),
  );
  final k = unhex(vectors['k_hex']);
  final d = unhex(vectors['d_hex']);
  final s = unhex(vectors['s_hex']);
  final content = utf8.encode(vectors['row']['content']);
  final lockedText = vectors['row']['locked_text'];
  final hashHex = vectors['row']['hash_hex'];
  final rowHex = vectors['row']['row_hex'];

  test('fixed example: key id, hash and halves', () async {
    expect(await cipher.keyId(k), equals(unhex(vectors['key_id_hex'])));
    expect(await cipher.textHash(lockedText), equals(unhex(hashHex)));
    expect(await cipher.join(BackupKeyHalves(d: d, s: s)), equals(k));
  });

  test('fixed example row opens', () async {
    final row = unhex(rowHex);
    final opened = await cipher.open(k, binding(), row);
    expect(opened, equals(Uint8List.fromList(content)));
  });

  test('split and join', () async {
    final key = await cipher.makeKey();
    expect(key.length, equals(32));
    final halves = await cipher.split(key);
    expect(halves.d.length, equals(32));
    expect(halves.s.length, equals(32));
    for (var i = 0; i < 32; i++) {
      expect(halves.d[i] ^ halves.s[i], equals(key[i]));
    }
    expect(await cipher.join(halves), equals(key));
    expect(halves.d, isNot(equals(key)));
    expect(halves.s, isNot(equals(key)));
  });

  test('every bound field is checked', () async {
    final content = Uint8List.fromList(utf8.encode('x'));

    // Lock and open with correct binding
    final row = await cipher.lock(k, binding(), content);
    expect(await cipher.open(k, binding(), row), content);

    // Prepare wrong bindings
    const other = '66666666-6666-4666-8666-666666666666';
    final h = unhex(vectors['row']['hash_hex'] as String);
    h[0] ^= 1;

    final wrongBindings = [
      binding(owner: other),
      binding(chat: other),
      binding(message: other),
      binding(sender: other),
      binding(version: 8),
      binding(hash: h),
    ];

    for (final wrong in wrongBindings) {
      await expectLater(
        cipher.open(k, wrong, row),
        throwsA(isA<BackupException>()),
      );
    }

    // Reaction row
    final reaction = binding(
      kind: BackupRowKind.reaction,
      actor: '55555555-5555-4555-8555-555555555555',
    );
    final rr = await cipher.lock(k, reaction, content);
    expect(await cipher.open(k, reaction, rr), content);
    await expectLater(
      cipher.open(k, binding(kind: BackupRowKind.reaction, actor: other), rr),
      throwsA(isA<BackupException>()),
    );
  });

  test('damaged rows and bad input throw BackupException', () async {
    final badRows = [
      Uint8List(0),
      Uint8List.fromList(unhex(rowHex).sublist(0, unhex(rowHex).length - 1)),
      Uint8List.fromList(unhex(rowHex) + [0]),
      Uint8List.fromList(unhex(rowHex).map((b) => b ^ 0x01).toList()),
    ];
    for (final br in badRows) {
      await expectLater(
        cipher.open(k, binding(), br),
        throwsA(isA<BackupException>()),
      );
    }

    final wrongKey = await cipher.makeKey();
    await expectLater(
      cipher.open(wrongKey, binding(), unhex(rowHex)),
      throwsA(isA<BackupException>()),
    );

    await expectLater(
      cipher.open(Uint8List(31), binding(), unhex(rowHex)),
      throwsA(isA<BackupException>()),
    );
    await expectLater(
      cipher.open(Uint8List(33), binding(), unhex(rowHex)),
      throwsA(isA<BackupException>()),
    );

    final badBinding = binding(owner: 'nope');
    await expectLater(
      cipher.lock(k, badBinding, Uint8List.fromList(content)),
      throwsA(isA<BackupException>()),
    );

    final largeContent = Uint8List(51197);
    await expectLater(
      cipher.lock(k, binding(), largeContent),
      throwsA(isA<BackupException>()),
    );

    // Verify toString
    try {
      await cipher.open(k, binding(), Uint8List(0));
    } catch (e) {
      expect(e.toString(), equals('BackupException'));
    }
  });

  test('row sizes', () async {
    final sizes = [0, 253, 51196];
    final expected = [297, 553, 51241];
    for (var i = 0; i < sizes.length; i++) {
      final content = Uint8List.fromList(List<int>.filled(sizes[i], 0x41));
      final locked = await cipher.lock(k, binding(), content);
      expect(locked.length, equals(expected[i]));
      final opened = await cipher.open(k, binding(), locked);
      expect(opened, equals(content));
    }
  });
}

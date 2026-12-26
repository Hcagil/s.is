import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';

import '../../../support/secure_channel_fake.dart';

Future<String> entry(String u, Uint8List k) async {
  final id = await RustBackupCipher().keyId(k);
  final hex = id.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return 'sis.backup.key.$u.$hex';
}

void main() {
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fake = SecureChannelFake()..install();
    store = SecureBackupKeyStore(RustBackupCipher());
  });

  test('two saves at once of different keys keep both', () async {
    final results = await Future.wait([
      store.save('a', k1).then((_) => true).catchError((_) => false),
      store.save('a', k2).then((_) => true).catchError((_) => false),
    ]);

    expect(
      results.where((r) => r).length,
      2,
      reason: 'both saves should succeed',
    );

    final id1 = await RustBackupCipher().keyId(k1);
    final id2 = await RustBackupCipher().keyId(k2);

    expect(await store.read('a', id1), k1);
    expect(await store.read('a', id2), k2);
  });

  test(
    'delete for another person leaves an entry that cannot be read',
    () async {
      final e = await entry('a', k1);
      fake.put(null, e, 'garbage');

      try {
        await store.delete('b', await RustBackupCipher().keyId(k1));
      } catch (_) {}

      expect(fake.get(null, e), 'garbage');
    },
  );

  test(
    'delete for another person leaves a newer entry of someone else',
    () async {
      final e = await entry('a', k1);
      fake.put(null, e, '{"v":99,"u":"a","k":"AAAA"}');

      try {
        await store.delete('b', await RustBackupCipher().keyId(k1));
      } catch (_) {}

      expect(fake.get(null, e), '{"v":99,"u":"a","k":"AAAA"}');
    },
  );
}

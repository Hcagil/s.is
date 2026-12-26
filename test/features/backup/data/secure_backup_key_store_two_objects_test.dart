import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';

import '../../../support/secure_channel_fake.dart';

Future<String> name(String u, Uint8List k) async {
  final keyId = await RustBackupCipher().keyId(k);
  final hex = keyId.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return 'sis.backup.key.$u.$hex';
}

void main() {
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore a;
  late SecureBackupKeyStore b;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fake = SecureChannelFake()..install();
    a = SecureBackupKeyStore(RustBackupCipher());
    b = SecureBackupKeyStore(RustBackupCipher());
  });

  test('two objects save at once, the first key is never lost', () async {
    final results = await Future.wait([
      a.save('a', k1).then((_) => true).catchError((_) => false),
      b.save('a', k2).then((_) => true).catchError((_) => false),
    ]);

    expect(results, [true, true]);

    final storedA = await a.read('a', await RustBackupCipher().keyId(k1));
    expect(storedA, k1);
    final storedB = await b.read('a', await RustBackupCipher().keyId(k1));
    expect(storedB, k1);
  });

  test('delete on one then save on the other, at once', () async {
    await a.save('a', k1);
    await Future.wait([
      a.delete('a', await RustBackupCipher().keyId(k1)),
      b.save('a', k2),
    ]);
    expect(await a.read('a', await RustBackupCipher().keyId(k2)), k2);
    expect(await b.read('a', await RustBackupCipher().keyId(k2)), k2);
  });

  test('save on one then erase on the other, at once', () async {
    await Future.wait([a.save('a', k1), b.eraseAnyPersonsKey()]);
    expect(fake.get(null, await name('a', k1)), isNull);
  });

  test('erase then save at once', () async {
    await a.save('a', k1);
    await Future.wait([a.eraseAnyPersonsKey(), b.save('a', k2)]);
    expect(await a.read('a', await RustBackupCipher().keyId(k2)), k2);
    expect(await b.read('a', await RustBackupCipher().keyId(k2)), k2);
  });

  test('a failed call does not block the next', () async {
    fake.failWrite = (_, _) => true;
    await expectLater(a.save('a', k1), throwsA(anything));
    fake.failWrite = (_, _) => false;
    await b.save('a', k2);
    expect(await a.read('a', await RustBackupCipher().keyId(k2)), k2);
    expect(await b.read('a', await RustBackupCipher().keyId(k2)), k2);
  });
}

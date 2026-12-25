import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';

void main() {
  test('Olm starts the Rust library first, then backup works', () async {
    final account = await OlmKeyEngine().create();
    expect(account.identityKey, hasLength(43));
    final key = await RustBackupCipher().makeKey();
    expect(key, hasLength(32));
    expect(await RustBackupCipher().keyId(key), hasLength(16));
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';

void main() {
  test('backup starts the Rust library first, then Olm works', () async {
    final key = await RustBackupCipher().makeKey();
    expect(key, hasLength(32));
    final account = await OlmKeyEngine().create();
    expect(account.identityKey, hasLength(43));
    expect(await RustBackupCipher().keyId(key), hasLength(16));
  });
}

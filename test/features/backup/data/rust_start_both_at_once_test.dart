import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';

void main() {
  test('backup and Olm start the Rust library at the same time', () async {
    final keyFuture = RustBackupCipher().makeKey();
    final accountFuture = OlmKeyEngine().create();
    final key = await keyFuture;
    final account = await accountFuture;
    expect(key, hasLength(32));
    expect(account.identityKey, hasLength(43));
  });
}

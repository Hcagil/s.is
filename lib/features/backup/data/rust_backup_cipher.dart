import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;

import '../../../data/crypto/rust/api/backup_crypto.dart' as rust;
import '../../../data/crypto/rust_ready.dart';
import '../domain/backup.dart';

/// The backup's locking, done in Rust (rust/src/api/backup_crypto.rs).
final class RustBackupCipher implements BackupCipher {
  Future<T> _run<T>(T Function() body) async {
    try {
      await ensureRustLib();
      return body();
    } catch (_) {
      // No detail: never a key or content in an error.
      throw const BackupException();
    }
  }

  @override
  Future<Uint8List> makeKey() => _run(rust.backupMakeKey);

  @override
  Future<Uint8List> keyId(Uint8List key) =>
      _run(() => rust.backupKeyId(key: key));

  @override
  Future<BackupKeyHalves> split(Uint8List key) => _run(() {
    final h = rust.backupSplitKey(key: key);
    return BackupKeyHalves(d: h.d, s: h.s);
  });

  @override
  Future<Uint8List> join(BackupKeyHalves halves) =>
      _run(() => rust.backupJoinKey(d: halves.d, s: halves.s));

  @override
  Future<Uint8List> textHash(String lockedText) =>
      _run(() => rust.backupTextHash(ciphertext: lockedText));

  @override
  Future<Uint8List> lock(
    Uint8List key,
    BackupRowBinding binding,
    Uint8List content,
  ) => _run(
    () => rust.backupLockRow(
      key: key,
      binding: _binding(binding),
      content: content,
    ),
  );

  @override
  Future<Uint8List> open(
    Uint8List key,
    BackupRowBinding binding,
    Uint8List row,
  ) => _run(
    () => rust.backupOpenRow(key: key, binding: _binding(binding), row: row),
  );

  static rust.BackupRowBinding _binding(BackupRowBinding b) =>
      rust.BackupRowBinding(
        owner: b.owner,
        version: PlatformInt64Util.from(b.version),
        chat: b.chat,
        message: b.message,
        sender: b.sender,
        kind: switch (b.kind) {
          BackupRowKind.message => rust.BackupRowKind.message,
          BackupRowKind.reaction => rust.BackupRowKind.reaction,
        },
        actor: b.actor,
        hash: b.hash,
      );
}

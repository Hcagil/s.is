import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../domain/backup.dart';

/// The backup keys in the platform's secure storage (Keystore / Keychain), one
/// entry per person, named and checked by user id. Sign-out does not delete it.
final class SecureBackupKeyStore implements BackupKeyStore {
  SecureBackupKeyStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            // A read error must never delete the key: it throws, and callers
            // retry later.
            aOptions: AndroidOptions(resetOnError: false),
            // This device only, and not the notification extension's group.
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  static const _prefix = 'sis.backup.key.';
  static Future<void> _tail = Future<void>.value();
  final FlutterSecureStorage _storage;

  // The platform's error text can hold entry names; it never leaves here.
  Future<T> _keyStore<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (_) {
      throw const BackupException(BackupFailureKind.keyStore);
    }
  }

  Future<T> _queued<T>(Future<T> Function() body) {
    final run = _tail.then((_) => body());
    _tail = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<Uint8List?> _load(String userId) async {
    final raw = await _keyStore(() => _storage.read(key: '$_prefix$userId'));
    if (raw == null) return null;
    // A FormatException quotes its input (the key): it never leaves here.
    try {
      if (jsonDecode(raw)
          case {'v': 1, 'u': final String u, 'k': final String k}
          when u == userId) {
        final key = base64Decode(k);
        if (key.length == 32) return key;
      }
    } on FormatException {
      throw const BackupException();
    }
    throw const BackupException();
  }

  @override
  Future<Uint8List?> read(String userId) async {
    if (userId.isEmpty) return null;
    return _load(userId);
  }

  @override
  Future<void> save(String userId, Uint8List key) async {
    if (userId.isEmpty || key.length != 32) throw const BackupException();
    return _queued(() async {
      final e = await _load(userId);
      if (e != null) {
        if (base64Encode(e) == base64Encode(key)) return;
        throw const BackupException();
      }
      await _keyStore(
        () => _storage.write(
          key: '$_prefix$userId',
          value: jsonEncode({'v': 1, 'u': userId, 'k': base64Encode(key)}),
        ),
      );
    });
  }

  @override
  Future<void> delete(String userId) async {
    if (userId.isEmpty) return;
    return _queued(() async {
      if (await _load(userId) == null) return;
      await _keyStore(() => _storage.delete(key: '$_prefix$userId'));
    });
  }

  @override
  Future<void> discard(String userId, Uint8List key) async {
    if (userId.isEmpty) return;
    return _queued(() async {
      final e = await _load(userId);
      if (e == null || base64Encode(e) != base64Encode(key)) return;
      await _keyStore(() => _storage.delete(key: '$_prefix$userId'));
    });
  }

  @override
  Future<void> eraseAnyPersonsKey() => _queued(() async {
    final all = await _keyStore(() => _storage.readAll());
    for (final name in all.keys.where((n) => n.startsWith(_prefix))) {
      await _keyStore(() => _storage.delete(key: name));
    }
  });
}

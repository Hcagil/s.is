import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/backup.dart';

/// The backup keys in the platform's secure storage (Keystore / Keychain), one
/// entry per person and key id, named and checked by both. Sign-out does not
/// delete it.
final class SecureBackupKeyStore implements BackupKeyStore {
  SecureBackupKeyStore(this._cipher, [FlutterSecureStorage? storage])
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
  // The entry names (never a key), outside secure storage: one unreadable entry
  // anywhere can make Android's readAll fail, and erasing must still work.
  static const _listKey = 'sis.backup.key.names';
  static final _shape = RegExp(r'^sis\.backup\.key\..+\.[0-9a-f]{32}$');
  static Future<void> _tail = Future<void>.value();
  final FlutterSecureStorage _storage;
  final BackupCipher _cipher;

  static String _hex(Uint8List id) =>
      id.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static String _name(String userId, Uint8List keyId) {
    if (userId.isEmpty || keyId.length != 16) throw const BackupException();
    return '$_prefix$userId.${_hex(keyId)}';
  }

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

  // Only backup entry names come back: a damaged list never names another entry.
  Future<List<String>> _noted() => _keyStore(() async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_listKey) ?? const [];
    return list.where(_shape.hasMatch).toList();
  });

  Future<void> _note(List<String> names) => _keyStore(() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setStringList(_listKey, names)) {
      throw const BackupException();
    }
  });

  Future<void> _remember(String name) async {
    final names = await _noted();
    if (!names.contains(name)) await _note([...names, name]);
  }

  Future<Uint8List?> _load(String userId, Uint8List keyId) async {
    final name = _name(userId, keyId);
    final raw = await _keyStore(() => _storage.read(key: name));
    if (raw == null) return null;
    // A FormatException quotes its input (the key): it never leaves here.
    try {
      if (jsonDecode(raw)
          case {
            'v': 1,
            'u': final String u,
            'i': final String i,
            'k': final String k,
          }
          when u == userId && i == _hex(keyId)) {
        final key = base64Decode(k);
        // The name is recomputed from the key: a foreign key never passes.
        if (key.length == 32 && _hex(await _cipher.keyId(key)) == i) return key;
      }
    } on FormatException {
      throw const BackupException();
    }
    throw const BackupException();
  }

  @override
  Future<Uint8List?> read(String userId, Uint8List keyId) async {
    if (userId.isEmpty) return null;
    return _load(userId, keyId);
  }

  @override
  Future<void> save(String userId, Uint8List key) async {
    if (userId.isEmpty || key.length != 32) throw const BackupException();
    return _queued(() async {
      final id = await _cipher.keyId(key);
      final e = await _load(userId, id);
      if (e != null && base64Encode(e) != base64Encode(key)) {
        throw const BackupException();
      }
      // Noted before the write: a written entry is never missing from the list.
      await _remember(_name(userId, id));
      if (e != null) return;
      await _keyStore(
        () => _storage.write(
          key: _name(userId, id),
          value: jsonEncode({
            'v': 1,
            'u': userId,
            'i': _hex(id),
            'k': base64Encode(key),
          }),
        ),
      );
    });
  }

  @override
  Future<void> delete(String userId, Uint8List keyId) async {
    if (userId.isEmpty) return;
    return _queued(() async {
      final name = _name(userId, keyId);
      await _keyStore(() => _storage.delete(key: name));
      await _note((await _noted())..remove(name));
    });
  }

  @override
  Future<void> eraseAnyPersonsKey() => _queued(() async {
    var failed = false;
    Future<T?> attempt<T>(Future<T> Function() call) async {
      try {
        return await call();
      } on BackupException {
        failed = true;
        return null;
      }
    }

    final listed = await attempt(_noted) ?? const <String>[];
    final all = await attempt(() => _keyStore(() => _storage.readAll()));
    final left = <String>{};
    for (final name in {
      ...listed,
      ...?all?.keys.where((n) => n.startsWith(_prefix)),
    }) {
      final done = await attempt(() async {
        await _keyStore(() => _storage.delete(key: name));
        return true;
      });
      if (done == null) left.add(name);
    }
    if (listed.isNotEmpty) {
      await attempt(() => _note(listed.where(left.contains).toList()));
    }
    // Success only when everything could be listed and removed.
    if (failed) throw const BackupException(BackupFailureKind.keyStore);
  });
}

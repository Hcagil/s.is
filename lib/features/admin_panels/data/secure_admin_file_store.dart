import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/failure.dart';
import '../domain/admin_file_entry.dart';

/// Admin panel files in the platform's secure storage (Keystore / Keychain), in their own entry.
final class SecureAdminFileStore implements AdminFileStore {
  SecureAdminFileStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            // A read error must never delete the entry: it is treated as no files.
            aOptions: AndroidOptions(resetOnError: false),
            // This device only: files must never travel in an iCloud or Finder backup.
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  static const _name = 'sis.admin.files';
  final FlutterSecureStorage _storage;

  @override
  Future<List<AdminFileEntry>> load() async {
    try {
      final raw = await _storage.read(key: _name);
      if (raw == null) return [];
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['v'] != 1) return [];
      final e = json['e'];
      if (e is! List) return [];
      return [
        for (final item in e)
          if (item is Map)
            AdminFileEntry.fromJson(Map<String, Object?>.from(item)),
      ].whereType<AdminFileEntry>().toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> save(List<AdminFileEntry> entries) async {
    try {
      if (entries.isEmpty) {
        await _storage.delete(key: _name);
        return;
      }
      await _storage.write(
        key: _name,
        value: jsonEncode({
          'v': 1,
          'e': [for (final e in entries) e.toJson()],
        }),
      );
    } catch (_) {
      throw const SessionStoreFailure();
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: _name);
    } catch (_) {
      throw const SessionStoreFailure();
    }
  }
}

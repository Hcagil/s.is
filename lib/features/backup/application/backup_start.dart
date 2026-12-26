import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../domain/backup.dart';
import '../domain/backup_server.dart';

/// A version this phone can write to, and its key. Never printed.
final class BackupTarget {
  const BackupTarget(this.version, this.key);

  final int version;
  final Uint8List key;
}

/// Can a key still arrive late on this phone? This build has no source that can
/// (no cloud yet); while true, no new version is started.
bool backupKeyCanArriveLate() => false;

/// The start sequence: which version and key this phone writes to.
final class BackupStarter {
  BackupStarter(this._remote, this._keys, this._cipher);

  // The key store has no limit of its own; a timeout means unknown, never "no key".
  static const Duration _keyWait = Duration(seconds: 10);

  final BackupRemote _remote;
  final BackupKeyStore _keys;
  final BackupCipher _cipher;

  Future<Uint8List?> _read(String me, Uint8List id) =>
      _keys.read(me, id).timeout(_keyWait);

  /// Asks the server first. [canStart] = a new version may be made.
  Future<({BackupTarget? target, bool canStart, int? seen})> find(
    String me,
  ) async {
    final versions = await _remote.state();
    final current = versions.where((v) => v.current).firstOrNull;
    if (current != null) {
      // Switched off: this phone never replaces it.
      if (current.closing) {
        return (target: null, canStart: false, seen: current.version);
      }
      final key = await _read(me, current.keyId);
      if (key != null) {
        return (
          target: BackupTarget(current.version, key),
          canStart: false,
          seen: current.version,
        );
      }
    }
    // Back to an own older version. A refusal deletes nothing: the key was not made now.
    for (final v in versions) {
      if (v.current || v.closing) continue;
      final key = await _read(me, v.keyId);
      if (key == null) continue;
      final number = await _remote.start(v.keyId, current?.version);
      return (target: BackupTarget(number, key), canStart: false, seen: number);
    }
    return (
      target: null,
      canStart: !backupKeyCanArriveLate(),
      seen: current?.version,
    );
  }

  /// A new version: save the key, read it back, only then tell the server.
  /// Only after [find] answered.
  Future<BackupTarget> start(String me, int? seen) async {
    final key = await _cipher.makeKey();
    final id = await _cipher.keyId(key);
    await _keys.save(me, key).timeout(_keyWait);
    final back = await _read(me, id);
    if (back == null || base64Encode(back) != base64Encode(key)) {
      throw const BackupException();
    }
    try {
      return BackupTarget(await _remote.start(id, seen), key);
    } on BackupServerException catch (e) {
      // Only a definite refusal of the key made just now; unknown = kept.
      if (e.error == BackupServerError.changed ||
          e.error == BackupServerError.limit) {
        await _keys.delete(me, id).timeout(_keyWait);
      }
      rethrow;
    }
  }
}

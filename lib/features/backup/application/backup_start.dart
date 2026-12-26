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

  // The key of a start with no answer yet: tried again, not another one made.
  Uint8List? _unanswered;

  // The person may have changed while the key was read or made.
  static void _check(bool Function()? still) {
    if (still != null && !still()) throw const BackupException();
  }

  Future<Uint8List?> _read(String me, Uint8List id) =>
      _keys.read(me, id).timeout(_keyWait);

  /// Asks the server first. [canStart] = a new version may be made; [broken] =
  /// a version whose entry the platform could not read.
  Future<
    ({BackupTarget? target, bool canStart, int? seen, BackupVersion? broken})
  >
  find(String me, {bool Function()? still}) async {
    final versions = await _remote.state();
    final current = versions.where((v) => v.current).firstOrNull;
    // Switched off: this phone never replaces it.
    if (current != null && current.closing) {
      return (
        target: null,
        canStart: false,
        seen: current.version,
        broken: null,
      );
    }
    BackupVersion? broken;
    final open = [
      ?current,
      for (final v in versions)
        if (!v.current && !v.closing) v,
    ];
    for (final v in open) {
      final Uint8List? key;
      try {
        key = await _read(me, v.keyId);
      } on BackupException catch (e) {
        // Wrong content is for good: the next one. A platform error is
        // undecided: the others first. No answer (timeout) stops all of it.
        if (e.kind == BackupFailureKind.keyStore) broken ??= v;
        continue;
      }
      if (key == null) continue;
      // Back to an own older version. A refusal deletes nothing: the key was
      // not made now.
      if (!v.current) _check(still);
      final number = v.current
          ? v.version
          : await _remote.start(v.keyId, current?.version);
      _unanswered = null;
      return (
        target: BackupTarget(number, key),
        canStart: false,
        seen: number,
        broken: null,
      );
    }
    return (
      target: null,
      canStart: !backupKeyCanArriveLate(),
      seen: current?.version,
      broken: broken,
    );
  }

  /// A new version: save the key, read it back, only then tell the server.
  /// Only after [find] answered.
  Future<BackupTarget> start(
    String me,
    int? seen, {
    BackupVersion? broken,
    bool Function()? still,
  }) async {
    // A reused key may already be a version on the server: never deleted.
    final made = _unanswered == null;
    final key = _unanswered ?? await _cipher.makeKey();
    final id = await _cipher.keyId(key);
    await _keys.save(me, key).timeout(_keyWait);
    // Saved: a retry uses it again, whatever fails from here on.
    _unanswered = key;
    final back = await _read(me, id);
    if (back == null || base64Encode(back) != base64Encode(key)) {
      throw const BackupException();
    }
    // The new key saves and reads, so the store works: the broken entry once
    // more.
    if (broken != null) {
      Uint8List? old;
      try {
        old = await _read(me, broken.keyId);
      } on BackupException {
        old = null;
      }
      if (old != null) {
        _unanswered = null;
        // Only the key made just now.
        if (made) await _keys.delete(me, id).timeout(_keyWait);
        if (!broken.current) _check(still);
        final number = broken.current
            ? broken.version
            : await _remote.start(broken.keyId, seen);
        return BackupTarget(number, old);
      }
    }
    _check(still);
    try {
      final number = await _remote.start(id, seen);
      _unanswered = null;
      return BackupTarget(number, key);
    } on BackupServerException catch (e) {
      // Only a definite refusal of the key made just now; unknown = kept.
      if (e.error == BackupServerError.changed ||
          e.error == BackupServerError.limit) {
        _unanswered = null;
        // An orphan entry is harmless; the server's answer must get through.
        try {
          if (made) await _keys.delete(me, id).timeout(_keyWait);
        } catch (_) {}
      }
      rethrow;
    }
  }
}

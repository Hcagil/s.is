import 'dart:typed_data';

import 'backup.dart';

/// One of the person's backup versions; closing = switched off, waiting to be erased.
final class BackupVersion {
  const BackupVersion({
    required this.version,
    required this.keyId,
    required this.current,
    required this.closing,
  });

  final int version;
  final Uint8List keyId;
  final bool current;
  final bool closing;
}

/// A locked row to be saved.
final class BackupPutRow {
  const BackupPutRow({
    required this.message,
    required this.kind,
    required this.actor,
    required this.hash,
    required this.data,
  });

  final String message;
  final BackupRowKind kind;
  final String actor;
  final Uint8List hash;
  final Uint8List data;
}

enum BackupPutResult { saved, exists, stale, refused }

/// The server's answer for one row sent.
final class BackupAnswer {
  const BackupAnswer({
    required this.message,
    required this.actor,
    required this.result,
  });

  final String message;
  final String actor;
  final BackupPutResult result;
}

/// A row as the server's backup holds it.
final class BackupStoredRow {
  const BackupStoredRow({
    required this.message,
    required this.actor,
    required this.hash,
    required this.data,
  });

  final String message;
  final String actor;
  final Uint8List hash;
  final Uint8List data;
}

/// A message row as the server holds it.
final class BackupLockedRow {
  const BackupLockedRow({
    required this.id,
    required this.sender,
    required this.chat,
    required this.edited,
    required this.deleted,
    required this.ciphertext,
  });

  final String id;
  final String sender;
  final String chat;
  final bool edited;
  final bool deleted;
  final String? ciphertext;
}

/// badInput = the server refused the whole call as bad input.
enum BackupServerError { changed, limit, deadlock, offline, other, badInput }

/// No detail on purpose: never a key or content.
final class BackupServerException implements Exception {
  const BackupServerException(this.error);

  final BackupServerError error;

  @override
  String toString() => 'BackupServerException(${error.name})';
}

/// The backup calls; every failure is a [BackupServerException].
abstract interface class BackupRemote {
  /// Newest version first.
  Future<List<BackupVersion>> state();

  Future<int> start(Uint8List keyId, int? seen);

  Future<List<BackupAnswer>> put(int version, List<BackupPutRow> rows);

  Future<List<BackupStoredRow>> get(int version, List<String> messageIds);

  Future<List<BackupLockedRow>> locked(List<String> messageIds);
}

/// One thing on this phone not yet saved.
final class BackupItem {
  const BackupItem({
    required this.chat,
    required this.message,
    required this.sender,
    required this.actor,
    required this.kind,
    required this.order,
    required this.hash,
    required this.changed,
    required this.editedHere,
    required this.content,
    required this.judged,
    this.broken = false,
  });

  final String chat;
  final String message;
  final String sender;
  final String actor;
  final BackupRowKind kind;

  /// For paging, microseconds.
  final int order;

  /// Hex SHA-256 of the locked text the content belongs to; null = an older own text with no noted hash.
  final String? hash;

  /// The stored text no longer matches the noted one: never sent.
  final bool changed;
  final bool editedHere;
  final Uint8List content;

  /// The hash and edit time a row is judged by; a row left out for good is
  /// looked at again when this changes. ('' for a reaction)
  final String judged;

  /// The stored row cannot be read: left out, the others go on.
  final bool broken;
}

/// What this phone holds that may be saved.
abstract interface class BackupSource {
  /// Rows of [kind] not yet saved in [version] (null = nothing saved), strictly
  /// after [after], in a fixed order, at most [limit].
  Future<List<BackupItem>> pending(
    BackupRowKind kind, {
    required String me,
    required int? version,
    BackupItem? after,
    int limit = 50,
  });

  Future<void> markSaved(
    int version,
    List<({String message, String actor, String hash})> rows,
  );

  /// Remembers rows that can never be saved, all in one write; [pending]
  /// leaves them out until their `judged` changes.
  Future<void> markSkipped(
    List<({String message, String actor, String reason, String judged})> rows,
  );

  Future<DateTime?> pausedUntil();

  Future<void> pauseUntil(DateTime until);

  /// Fires when a message or a reaction was written on this phone.
  Stream<void> changes();
}

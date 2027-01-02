// test/support/backup_upload_fakes.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/domain/backup_server.dart';

/// Fake implementation of [BackupRemote] for testing.
class FakeRemote implements BackupRemote {
  final List<BackupVersion> versions = <BackupVersion>[];
  int nextVersion = 1;
  int startCalls = 0;
  void Function()? onStart;
  final List<List<BackupPutRow>> puts = <List<BackupPutRow>>[];
  final List<List<String>> gets = <List<String>>[];
  final List<List<String>> lockedCalls = <List<String>>[];

  /// If set, the next call to [put] will throw a [BackupServerException] with this error.
  BackupServerError? Function(List<BackupPutRow> rows)? failPut;

  /// If set, the answer for each row in [put] will be this function's result.
  /// If null, the default answer is [BackupPutResult.saved].
  BackupPutResult Function(BackupPutRow row)? answer;

  /// If set, the next call to [start] will throw a [BackupServerException] with this error.
  BackupServerError? failStart;

  final Map<String, BackupLockedRow> lockedRows = <String, BackupLockedRow>{};
  final Map<String, BackupStoredRow> stored = <String, BackupStoredRow>{};

  @override
  Future<List<BackupVersion>> state() async {
    await Future<void>.delayed(Duration.zero);
    return List.of(versions);
  }

  @override
  Future<int> start(Uint8List keyId, int? seen) async {
    startCalls++;
    onStart?.call();
    if (failStart != null) {
      throw BackupServerException(failStart!);
    }
    final version = nextVersion++;
    // Mark all existing as not current
    for (final v in versions) {
      versions[versions.indexOf(v)] = BackupVersion(
        version: v.version,
        keyId: v.keyId,
        current: false,
        closing: v.closing,
      );
    }
    final newVersion = BackupVersion(
      version: version,
      keyId: keyId,
      current: true,
      closing: false,
    );
    versions.add(newVersion);
    return version;
  }

  @override
  Future<List<BackupAnswer>> put(int version, List<BackupPutRow> rows) async {
    puts.add(rows);
    if (failPut != null) {
      final err = failPut!(rows);
      if (err != null) {
        throw BackupServerException(err);
      }
    }
    final results = <BackupAnswer>[];
    for (final row in rows) {
      final res = answer?.call(row) ?? BackupPutResult.saved;
      results.add(
        BackupAnswer(message: row.message, actor: row.actor, result: res),
      );
    }
    return results;
  }

  @override
  Future<List<BackupStoredRow>> get(
    int version,
    List<String> messageIds,
  ) async {
    gets.add(messageIds);
    final res = <BackupStoredRow>[];
    for (final id in messageIds) {
      final row = stored[id];
      if (row != null) {
        res.add(row);
      }
    }
    return res;
  }

  @override
  Future<List<BackupLockedRow>> locked(List<String> messageIds) async {
    lockedCalls.add(messageIds);
    final res = <BackupLockedRow>[];
    for (final id in messageIds) {
      final row = lockedRows[id];
      if (row != null) {
        res.add(row);
      }
    }
    return res;
  }
}

/// Fake implementation of [BackupSource] for testing.
class FakeSource implements BackupSource {
  final List<BackupItem> items = <BackupItem>[];
  int failPending = 0;
  int pendingCalls = 0;
  final List<({String message, String actor, String hash})> saved =
      <({String message, String actor, String hash})>[];
  final List<({String message, String actor, String reason, String judged})>
  skippedRows =
      <({String message, String actor, String reason, String judged})>[];
  DateTime? paused;
  final StreamController<void> ctrl = StreamController<void>.broadcast();

  @override
  Future<List<BackupItem>> pending(
    BackupRowKind kind, {
    required String me,
    required int? version,
    BackupItem? after,
    int limit = 50,
  }) async {
    pendingCalls++;
    if (failPending > 0) {
      failPending--;
      throw StateError('read failed');
    }
    final afterOrder = after?.order ?? -1;
    final result = <BackupItem>[];
    for (final item in items) {
      if (item.kind != kind) continue;
      if (item.order <= afterOrder) continue;
      if (saved.any(
        (s) => s.message == item.message && s.actor == item.actor,
      )) {
        continue;
      }
      if (skippedRows.any(
        (s) =>
            s.message == item.message &&
            s.actor == item.actor &&
            s.judged == item.judged,
      )) {
        continue;
      }
      result.add(item);
      if (result.length >= limit) break;
    }
    return result;
  }

  @override
  Future<void> markSaved(
    int version,
    List<({String message, String actor, String hash})> rows,
  ) async {
    saved.addAll(rows);
    ctrl.add(null);
  }

  @override
  Future<void> markSkipped(
    List<({String message, String actor, String reason, String judged})> rows,
  ) async {
    skippedRows.addAll(rows);
    ctrl.add(null);
  }

  @override
  Future<DateTime?> pausedUntil() async => paused;

  @override
  Future<void> pauseUntil(DateTime until) async {
    paused = until;
    ctrl.add(null);
  }

  @override
  Stream<void> changes() => ctrl.stream;
}

/// Helper to create a [BackupItem] with default values.
BackupItem item(
  int n, {
  String? hash,
  bool broken = false,
  bool editedHere = false,
  bool changed = false,
  String sender = meId,
}) => BackupItem(
  chat: '00000000-0000-4000-8000-0000000000c1',
  message: mid(n),
  sender: sender,
  actor: backupNoActor,
  kind: BackupRowKind.message,
  order: n,
  hash: hash ?? 'ab' * 32,
  changed: changed,
  editedHere: editedHere,
  content: Uint8List.fromList([1, 2, 3]),
  judged: 'j$n',
  broken: broken,
);

/// The crypto binds rows to UUIDs, so test ids must be UUIDs.
const meId = '00000000-0000-4000-8000-0000000000aa';
String mid(int n) => '00000000-0000-4000-9000-${'$n'.padLeft(12, '0')}';

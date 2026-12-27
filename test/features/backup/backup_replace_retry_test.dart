import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/backup/application/backup_uploader.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/domain/backup_server.dart';

import '../../support/backup_upload_fakes.dart';

/// Version 1 answers `exists` for row 2 and holds a copy no key can open.
class _Remote extends FakeRemote {
  @override
  Future<List<BackupAnswer>> put(int version, List<BackupPutRow> rows) async {
    final out = await super.put(version, rows);
    return [
      for (final a in out)
        version == 1 && a.message == mid(2)
            ? BackupAnswer(
                message: a.message,
                actor: a.actor,
                result: BackupPutResult.exists,
              )
            : a,
    ];
  }
}

/// Like the phone's store: a saved mark counts only for its own version.
class _Source extends FakeSource {
  final Map<String, int> savedIn = {};

  @override
  Future<List<BackupItem>> pending(
    BackupRowKind kind, {
    required String me,
    required int? version,
    BackupItem? after,
    int limit = 50,
  }) async => [
    for (final i in items)
      if (i.kind == kind &&
          i.order > (after?.order ?? -1) &&
          (version == null || savedIn[i.message] != version) &&
          !skippedRows.any(
            (s) => s.message == i.message && s.judged == i.judged,
          ))
        i,
  ].take(limit).toList();

  @override
  Future<void> markSaved(
    int version,
    List<({String message, String actor, String hash})> rows,
  ) async {
    for (final r in rows) {
      savedIn[r.message] = version;
    }
    await super.markSaved(version, rows);
  }
}

Future<int> keyEntries() async => (await const FlutterSecureStorage().readAll())
    .keys
    .where((k) => k.startsWith('sis.backup.key.'))
    .length;

void main() {
  late _Remote remote;
  late _Source source;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    remote = _Remote();
    source = _Source();
  });

  Future<BackupUploader> firstVersion() async {
    final u = BackupUploader(
      remote: remote,
      source: source,
      keys: SecureBackupKeyStore(RustBackupCipher()),
      cipher: RustBackupCipher(),
      person: () => meId,
      debounce: const Duration(milliseconds: 10),
    );
    source.items.add(item(1));
    await u.run();
    expect(source.savedIn[mid(1)], 1);
    remote.stored[mid(2)] = BackupStoredRow(
      message: mid(2),
      actor: backupNoActor,
      hash: Uint8List.fromList(List.filled(32, 0xAB)),
      data: Uint8List.fromList(List.filled(64, 9)),
    );
    return u;
  }

  test(
    'a new version that fails to start offline is started on the next try',
    () async {
      final u = await firstVersion();
      source.items.add(item(2));
      remote.failStart = BackupServerError.offline;
      await u.run();
      expect(
        remote.versions.length,
        1,
        reason: 'the failed start made no version',
      );
      source.items.add(item(3));
      remote.failStart = null;
      await u.run();
      await u.run();
      expect(
        remote.versions.length,
        2,
        reason: 'the start must be tried again without a restart',
      );
      expect(remote.versions.last.current, isTrue);
      expect(source.skippedRows, isEmpty, reason: 'no row is skipped');
      expect(
        source.savedIn[mid(2)],
        2,
        reason: 'the row with the unopenable copy goes to the new version',
      );
      expect(
        source.savedIn[mid(3)],
        2,
        reason: 'a row from the time between goes to the new version',
      );
      u.dispose();
    },
  );

  test('a new version that fails to start with another passing error is started on the next try', () async {
    final u = await firstVersion();
    source.items.add(item(2));
    remote.failStart = BackupServerError.other;
    await u.run();
    expect(
      remote.versions.length,
      1,
      reason: 'the failed start made no version',
    );
    source.items.add(item(3));
    remote.failStart = null;
    await u.run();
    await u.run();
    expect(
      remote.versions.length,
      2,
      reason: 'the start must be tried again without a restart',
    );
    expect(remote.versions.last.current, isTrue);
    expect(source.skippedRows, isEmpty, reason: 'no row is skipped');
    expect(
      source.savedIn[mid(2)],
      2,
      reason: 'the row with the unopenable copy goes to the new version',
    );
    expect(
      source.savedIn[mid(3)],
      2,
      reason: 'a row from the time between goes to the new version',
    );
    u.dispose();
  });

  test(
    'a refused new version (changed) keeps the old one and deletes the new key',
    () async {
      final u = await firstVersion();
      source.items.add(item(2));
      remote.failStart = BackupServerError.changed;
      await u.run();
      expect(remote.versions.length, 1);
      expect(await keyEntries(), 1, reason: 'the refused key is deleted');
      u.dispose();
    },
  );

  test('a refused new version (limit) keeps the old one, deletes the new key and pauses a day', () async {
    final u = await firstVersion();
    source.items.add(item(2));
    remote.failStart = BackupServerError.limit;
    await u.run();
    expect(remote.versions.length, 1);
    expect(await keyEntries(), 1, reason: 'the refused key is deleted');
    expect(
      source.paused!.difference(DateTime.now()).inHours,
      inInclusiveRange(23, 24),
      reason: 'a refused start pauses a day',
    );
    u.dispose();
  });
}

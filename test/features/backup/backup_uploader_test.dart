// test/features/backup/backup_uploader_test.dart
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/application/backup_uploader.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/domain/backup_server.dart';

import '../../support/backup_upload_fakes.dart';

void main() {
  late FakeRemote remote;
  late FakeSource source;
  late String person;

  BackupUploader make() {
    return BackupUploader(
      remote: remote,
      source: source,
      keys: SecureBackupKeyStore(RustBackupCipher()),
      cipher: RustBackupCipher(),
      person: () => person,
      debounce: const Duration(milliseconds: 10),
    );
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    remote = FakeRemote();
    source = FakeSource();
    person = meId;
  });

  tearDown(() async {
    // nothing to dispose in fakes
  });

  test('one row is saved and marked, a second run sends nothing', () async {
    source.items.add(item(1));
    final u = make();
    await u.run();
    expect(remote.puts.length, 1);
    expect(remote.puts.first.length, 1);
    expect(remote.puts.first.first.message, mid(1));
    expect(source.saved.length, 1);
    expect(source.saved.first.message, mid(1));
    expect(remote.startCalls, 1);

    await u.run();
    expect(remote.puts.length, 1);
    expect(remote.startCalls, 1);
  });

  test('nothing to save makes no key version', () async {
    final u = make();
    await u.run();
    expect(remote.startCalls, 0);
    expect(remote.puts.isEmpty, true);
  });

  test('a broken row is counted unreadable and the others are saved', () async {
    source.items.addAll([item(1), item(2, broken: true), item(3)]);
    final u = make();
    await u.run();
    expect(source.saved.length, 2);
    expect(source.saved.any((s) => s.message == mid(2)), false);
    expect(u.skipped['unreadable'], 1);
  });

  test(
    'a stale answer for a text edited here is not saved and counted',
    () async {
      source.items.add(item(1, editedHere: true));
      remote.answer = (row) => BackupPutResult.stale;
      remote.lockedRows[mid(1)] = BackupLockedRow(
        id: mid(1),
        sender: meId,
        chat: '00000000-0000-4000-8000-0000000000c1',
        edited: true,
        deleted: false,
        ciphertext: 'AAAA',
      );
      final u = make();
      await u.run();
      expect(source.saved.isEmpty, true);
      expect(u.skipped['stale'], 1);
      expect(remote.puts.first.first.message, mid(1));
      // hash should be 32 bytes of 0xab
      expect(
        remote.puts.first.first.hash,
        Uint8List.fromList(List.filled(32, 0xAB)),
      );
    },
  );

  test('the person changes before the upload: nothing is sent', () async {
    source.items.add(item(1));
    remote.onStart = () => person = "other";
    final u = make();
    await u.run();
    expect(remote.puts.isEmpty, true);
    expect(source.saved.isEmpty, true);
  });

  test('a failing read is counted and tried again, never treated as nothing to save', () async {
    source.items.add(item(1));
    source.failPending = 1;
    final u = make();
    await u.run();
    expect(u.skipped['readFailed'], 1);
    expect(remote.puts.isEmpty, true);
    expect(remote.startCalls, 0);

    await u.run();
    expect(remote.puts.length, 1);
    expect(remote.startCalls, 1);
  });

  test(
    'one row the server refuses as bad input does not block the others',
    () async {
      source.items.addAll(List.generate(50, (i) => item(i + 1)));
      remote.failPut = (rows) => rows.any((r) => r.message == mid(17))
          ? BackupServerError.badInput
          : null;
      final u = make();
      await u.run();
      expect(source.saved.length, 49);
      expect(u.skipped['rejected'], 1);
      expect(remote.puts.length, lessThanOrEqualTo(41));
    },
  );

  test('offline does not halve', () async {
    source.items.addAll(List.generate(10, (i) => item(i + 1)));
    remote.failPut = (_) => BackupServerError.offline;
    final u = make();
    await u.run();
    expect(remote.puts.length, 1);
    expect(source.saved.isEmpty, true);
  });

  test('deadlock is retried up to 5 tries in all', () async {
    source.items.add(item(1));
    remote.failPut = (_) => BackupServerError.deadlock;
    final u = make();
    await u.run();
    expect(remote.puts.length, 5);
    expect(source.saved.isEmpty, true);
  });
}

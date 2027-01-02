// test/features/backup/backup_edges_test.dart
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/backup/application/backup_start.dart';
import 'package:sis/features/backup/application/backup_uploader.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/domain/backup_server.dart';

import '../../support/backup_upload_fakes.dart';
import '../../support/secure_channel_fake.dart';

String _hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// The server takes the start, but its answer never arrives.
class LostAnswerRemote extends FakeRemote {
  bool lose = true;
  @override
  Future<int> start(Uint8List keyId, int? seen) async {
    final v = await super.start(keyId, seen);
    if (lose) {
      lose = false;
      throw const BackupServerException(BackupServerError.offline);
    }
    return v;
  }
}

void main() {
  late FakeRemote remote;
  late FakeSource source;
  late String person;
  late SecureChannelFake fake;
  late BackupStarter starter;

  BackupUploader make() => BackupUploader(
    remote: remote,
    source: source,
    keys: SecureBackupKeyStore(RustBackupCipher()),
    cipher: RustBackupCipher(),
    person: () => person,
    debounce: const Duration(milliseconds: 10),
  );

  int entries() =>
      fake.items[null]?.keys
          .where((k) => k.startsWith('sis.backup.key.'))
          .length ??
      0;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    fake = SecureChannelFake()..install();
    SharedPreferences.setMockInitialValues({});
    remote = FakeRemote();
    source = FakeSource();
    person = meId;
    starter = BackupStarter(
      remote,
      SecureBackupKeyStore(RustBackupCipher()),
      RustBackupCipher(),
    );
  });

  tearDown(() async {
    // nothing to dispose in fakes
  });

  test('the person changes after the first batch', () async {
    source.items.addAll(List.generate(60, (i) => item(i + 1)));
    remote.failPut = (rows) {
      person = 'other';
      return null;
    };
    await make().run();
    expect(remote.puts.length, 1);
    expect(source.saved.length, lessThanOrEqualTo(50));
  });

  test('a full hour of rows pauses one hour and stays paused', () async {
    source.items.add(item(1));
    remote.failPut = (_) => BackupServerError.limit;
    await make().run();
    final d = source.paused!.difference(DateTime.now());
    expect(d.inMinutes, inInclusiveRange(58, 61));
    final n = remote.puts.length;
    await make().run();
    expect(remote.puts.length, n);
  });

  test('a refused start pauses a day and deletes the new key', () async {
    source.items.add(item(1));
    remote.failStart = BackupServerError.limit;
    await make().run();
    expect(
      source.paused!.difference(DateTime.now()).inHours,
      inInclusiveRange(23, 24),
    );
    expect(entries(), 0);
  });

  test('a pause far ahead is ignored', () async {
    source.paused = DateTime.now().add(const Duration(hours: 30));
    source.items.add(item(1));
    await make().run();
    expect(remote.puts.length, 1);
  });

  test('a pause within a day holds', () async {
    source.paused = DateTime.now().add(const Duration(hours: 2));
    source.items.add(item(1));
    await make().run();
    expect(remote.puts.isEmpty, true);
    expect(remote.startCalls, 0);
  });

  test('two runs at once make one key and one version', () async {
    source.items.add(item(1));
    final u = make();
    await Future.wait([u.run(), u.run()]);
    expect(remote.startCalls, 1);
    expect(entries(), 1);
    expect(remote.puts.length, 1);
  });

  test(
    'a start with no answer keeps the key and the next try uses the same one',
    () async {
      source.items.add(item(1));
      remote.failStart = BackupServerError.offline;
      final u = make();
      await u.run();
      expect(entries(), 1);
      final names = fake.items[null]!.keys.toSet();
      remote.failStart = null;
      await u.run();
      expect(entries(), 1);
      expect(fake.items[null]!.keys.toSet(), names);
      expect(remote.versions.length, 1);
    },
  );

  test('a platform error on the current key, an older key readable: the older one is used, nothing deleted', () async {
    final cipher = RustBackupCipher();
    final k1 = Uint8List.fromList(List.filled(32, 0x01));
    final k2 = Uint8List.fromList(List.filled(32, 0x02));
    await SecureBackupKeyStore(cipher).save(meId, k1);
    await SecureBackupKeyStore(cipher).save(meId, k2);
    final id1 = await cipher.keyId(k1);
    final id2 = await cipher.keyId(k2);
    remote.versions.add(
      BackupVersion(version: 1, keyId: id1, current: false, closing: false),
    );
    remote.versions.add(
      BackupVersion(version: 2, keyId: id2, current: true, closing: false),
    );
    fake.failRead = (g, key) => key != null && key.endsWith(_hex(id2));
    final r = await starter.find(meId);
    expect(r.target!.key, k1);
    expect(entries(), 2);
  });

  test(
    'the key store cannot be read at all: nothing is started or deleted',
    () async {
      final cipher = RustBackupCipher();
      final k = Uint8List.fromList(List.filled(32, 0x01));
      await SecureBackupKeyStore(cipher).save(meId, k);
      remote.versions.add(
        BackupVersion(
          version: 1,
          keyId: await cipher.keyId(k),
          current: true,
          closing: false,
        ),
      );
      fake.failRead = (_, _) => true;
      source.items.add(item(1));
      await make().run();
      expect(remote.startCalls, 0);
      expect(remote.puts.isEmpty, true);
      expect(entries(), 1);
    },
  );
  test('a start whose answer was lost: after a restart the phone finds its '
      'version by its key', () async {
    remote = LostAnswerRemote();
    source.items.add(item(1));
    await make().run();
    expect(remote.versions.length, 1);
    expect(remote.puts, isEmpty);
    await make().run();
    expect(remote.startCalls, 1);
    expect(remote.versions.length, 1);
    expect(entries(), 1);
    expect(remote.puts.length, 1);
  });
}

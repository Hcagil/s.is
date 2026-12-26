// test/features/backup/backup_start_test.dart
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/application/backup_start.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/domain/backup_server.dart';

import '../../support/backup_upload_fakes.dart';

/// A minimal implementation of [BackupKeyStore] used only for tests.
class Keys implements BackupKeyStore {
  final SecureBackupKeyStore _real = SecureBackupKeyStore(RustBackupCipher());
  final List<String> deleted = <String>[];
  bool hang = false;
  final Set<String> broken = <String>{};

  @override
  Future<Uint8List?> read(String userId, Uint8List keyId) async {
    if (hang) return Completer<Uint8List?>().future;
    final key = await _real.read(userId, keyId);
    if (key == null) return null;
    final hex = _hex(keyId);
    if (broken.contains(hex)) {
      // simulate garbage by writing a non‑binary value
      await FlutterSecureStorage().write(
        key: 'sis.backup.key.$userId.$hex',
        value: 'garbage',
      );
      return null;
    }
    return key;
  }

  @override
  Future<void> save(String userId, Uint8List key) async {
    await _real.save(userId, key);
  }

  @override
  Future<void> delete(String userId, Uint8List keyId) async {
    await _real.delete(userId, keyId);
    deleted.add(_hex(keyId));
  }

  @override
  Future<void> eraseAnyPersonsKey() async {
    await _real.eraseAnyPersonsKey();
  }

  String _hex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

void main() {
  late FakeRemote remote;
  late Keys keys;
  late String person;

  BackupStarter make() {
    return BackupStarter(remote, keys, RustBackupCipher());
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    remote = FakeRemote();
    keys = Keys();
    person = meId;
  });

  tearDown(() async {
    // nothing to dispose in fakes
  });

  test('current version, its key saved', () async {
    final key = Uint8List.fromList(List.filled(32, 0x01));
    final keyId = await RustBackupCipher().keyId(key);
    await keys.save(person, key);
    remote.versions.add(
      BackupVersion(version: 1, keyId: keyId, current: true, closing: false),
    );
    final result = await make().find(person);
    expect(result.target, isNotNull);
    expect(result.target!.version, 1);
    expect(result.target!.key, key);
    expect(remote.startCalls, 0);
  });

  test('no versions', () async {
    final result = await make().find(person);
    expect(result.target, isNull);
    expect(result.canStart, true);
    final target = await make().start(person, null);
    expect(target.version, 1);
    final readKey = await keys.read(
      person,
      await RustBackupCipher().keyId(target.key),
    );
    expect(readKey, isNotNull);
    expect(remote.startCalls, 1);
  });

  test('remote.failStart = changed', () async {
    remote.failStart = BackupServerError.changed;
    final key = Uint8List.fromList(List.filled(32, 0x02));
    await keys.save(person, key);
    await expectLater(
      make().start(person, null),
      throwsA(isA<BackupServerException>()),
    );
    expect(keys.deleted.length, 1);
    expect(remote.startCalls, 1);
  });

  test('remote.failStart = offline', () async {
    remote.failStart = BackupServerError.offline;
    final key = Uint8List.fromList(List.filled(32, 0x03));
    await keys.save(person, key);
    await expectLater(
      make().start(person, null),
      throwsA(isA<BackupServerException>()),
    );
    expect(keys.deleted.isEmpty, true);
    expect(remote.startCalls, 1);
  });

  test(
    'current version entry is garbage, older open version\'s key is saved',
    () async {
      final olderKey = Uint8List.fromList(List.filled(32, 0x04));
      final olderKeyId = await RustBackupCipher().keyId(olderKey);
      await keys.save(person, olderKey);
      final newerKey = Uint8List.fromList(List.filled(32, 0x05));
      final newerKeyId = await RustBackupCipher().keyId(newerKey);
      // write garbage for newer key
      await FlutterSecureStorage().write(
        key: 'sis.backup.key.$person.${_hex(newerKeyId)}',
        value: 'garbage',
      );
      remote.versions.addAll([
        BackupVersion(
          version: 1,
          keyId: olderKeyId,
          current: false,
          closing: false,
        ),
        BackupVersion(
          version: 2,
          keyId: newerKeyId,
          current: true,
          closing: false,
        ),
      ]);
      final result = await make().find(person);
      expect(result.target, isNotNull);
      expect(result.target!.key, olderKey);
      expect(remote.startCalls, 1);
      expect(remote.versions.last.keyId, olderKeyId);
    },
  );

  test('current version, hang = true', () async {
    keys.hang = true;
    final key = Uint8List.fromList(List.filled(32, 0x06));
    await keys.save(person, key);
    remote.versions.add(
      BackupVersion(
        version: 1,
        keyId: await RustBackupCipher().keyId(key),
        current: true,
        closing: false,
      ),
    );
    await expectLater(make().find(person), throwsA(anything));
    expect(remote.startCalls, 0);
    expect(keys.deleted, isEmpty);
  });
}

String _hex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

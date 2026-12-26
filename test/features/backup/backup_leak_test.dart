// test/features/backup/backup_leak_test.dart
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';
import 'package:sis/features/backup/application/backup_uploader.dart';
import 'package:sis/features/backup/domain/backup_server.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/backup_upload_fakes.dart';

BackupItem leaky(String text) => BackupItem(
  chat: '00000000-0000-4000-8000-0000000000c1',
  message: mid(1),
  sender: meId,
  actor: backupNoActor,
  kind: BackupRowKind.message,
  order: 1,
  hash: 'ab' * 32,
  changed: false,
  editedHere: false,
  content: Uint8List.fromList(utf8.encode(text)),
  judged: 'j',
  broken: false,
);

void main() {
  const text = 'GIZLI-METIN-7391';
  final k = Uint8List.fromList(List.generate(32, (i) => 200 - i));
  final forbidden = [
    text,
    base64Encode(k),
    base64UrlEncode(k),
    k.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
    k.toString(),
  ];

  late FakeRemote remote;
  late FakeSource source;
  late String person;
  late List<String> out;
  late void Function(String?, {int? wrapWidth}) oldPrint;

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
    out = [];
    oldPrint = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => out.add(m ?? '');
  });

  tearDown(() async {
    debugPrint = oldPrint;
  });

  test('no key or message text in any exception or log', () async {
    final errors = <String>[];

    // a) BackupServerError failPut
    for (final e in BackupServerError.values) {
      remote = FakeRemote();
      source = FakeSource();
      source.items.add(leaky(text));
      remote.failPut = (_) => e;
      final u = make();
      await runZoned(
        () async {
          await u.run();
          errors.addAll(u.skipped.entries.map((e) => e.toString()));
        },
        zoneSpecification: ZoneSpecification(
          print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
            out.add(line);
            return parent.print(zone, line);
          },
        ),
      );
    }

    // b) failStart
    for (final e in BackupServerError.values) {
      remote = FakeRemote();
      source = FakeSource();
      source.items.add(leaky(text));
      remote.failStart = e;
      final u = make();
      await runZoned(
        () async {
          await u.run();
          errors.addAll(u.skipped.entries.map((e) => e.toString()));
        },
        zoneSpecification: ZoneSpecification(
          print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
            out.add(line);
            return parent.print(zone, line);
          },
        ),
      );
    }

    // c) source.failPending
    remote = FakeRemote();
    source = FakeSource();
    source.items.add(leaky(text));
    source.failPending = 1;
    final u = make();
    await runZoned(
      () async {
        await u.run();
        errors.addAll(u.skipped.entries.map((e) => e.toString()));
      },
      zoneSpecification: ZoneSpecification(
        print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
          out.add(line);
          return parent.print(zone, line);
        },
      ),
    );

    // d) SecureBackupKeyStore read/write
    final store = SecureBackupKeyStore(RustBackupCipher());
    await store.save(meId, k);
    final cipher = RustBackupCipher();
    final keyId = await cipher.keyId(k);
    final hex = keyId.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    const storage = FlutterSecureStorage();
    await storage.write(
      key: 'sis.backup.key.$meId.$hex',
      value: 'garbage${base64Encode(k)}',
    );
    var thrown = 0;
    Future<void> expectThrow(Future<Object?> Function() f) async {
      try {
        await f();
      } catch (e) {
        thrown++;
        errors.add(e.toString());
      }
    }

    await expectThrow(() => store.read(meId, keyId));
    await expectThrow(() => store.save(meId, k));

    // e) RustBackupCipher lock/open
    final binding = BackupRowBinding(
      owner: meId,
      version: 1,
      chat: '00000000-0000-4000-8000-0000000000c1',
      message: 'x',
      sender: meId,
      kind: BackupRowKind.message,
      actor: backupNoActor,
      hash: Uint8List(32),
    );
    final content = Uint8List.fromList(utf8.encode(text));
    await expectThrow(() => cipher.lock(k, binding, content));
    await expectThrow(() => cipher.open(k, binding, content));
    expect(thrown, 4);

    // Assertions
    for (final line in out) {
      for (final f in forbidden) {
        expect(line.contains(f), isFalse);
      }
    }
    for (final e in errors) {
      for (final f in forbidden) {
        expect(e.contains(f), isFalse);
      }
    }
    expect(out.length + errors.length, greaterThan(3));
  });
}

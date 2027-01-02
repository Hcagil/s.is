import 'dart:typed_data';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/data/rust_backup_cipher.dart';

import '../../../support/secure_channel_fake.dart';

String bytesToHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore store;
  late RustBackupCipher cipher;

  const others = {
    'sis.store.key': 'aaa',
    'sis.olm.pickle.key': 'bbb',
    'sis.admin.panels': 'ccc',
  };

  void expectOthersKept() {
    for (final e in others.entries) {
      expect(fake.get(null, e.key), e.value);
    }
  }

  final Matcher keyStoreError = throwsA(
    isA<BackupException>()
        .having((e) => e.kind, 'kind', BackupFailureKind.keyStore)
        .having(
          (e) => e.toString(),
          'text',
          allOf(
            isNot(contains('AEADBadTagException')),
            isNot(contains('refused')),
            isNot(contains('-25308')),
            isNot(contains('-25300')),
          ),
        ),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fake = SecureChannelFake()..install();
    cipher = RustBackupCipher();
    store = SecureBackupKeyStore(cipher);
    for (final e in others.entries) {
      fake.put(null, e.key, e.value);
    }
  });

  test('erase removes every backup entry of every user and key', () async {
    final keyId1 = await cipher.keyId(k1);
    final keyId2 = await cipher.keyId(k2);
    await store.save('user1', k1);
    await store.save('user1', k2);
    await store.save('user2', k1);
    await store.save('user2', k2);

    await store.eraseAnyPersonsKey();

    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
      isNull,
    );
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId2)}'),
      isNull,
    );
    expect(
      fake.get(null, 'sis.backup.key.user2.${bytesToHex(keyId1)}'),
      isNull,
    );
    expect(
      fake.get(null, 'sis.backup.key.user2.${bytesToHex(keyId2)}'),
      isNull,
    );
    expectOthersKept();
  });

  test(
    'a listed entry that readAll leaves out (iPhone, not text) is still erased',
    () async {
      await store.save('user1', k1);
      final n = 'sis.backup.key.user1.${bytesToHex(await cipher.keyId(k1))}';
      fake.hiddenFromReadAll.add(n);
      await store.eraseAnyPersonsKey();
      expect(fake.get(null, n), isNull);
      expectOthersKept();
    },
  );
  test('erase removes an entry put directly with fake.put', () async {
    fake.put(
      null,
      'sis.backup.key.zed.00000000000000000000000000000000',
      'garbage',
    );
    await store.eraseAnyPersonsKey();
    expect(
      fake.get(null, 'sis.backup.key.zed.00000000000000000000000000000000'),
      isNull,
    );
    expectOthersKept();
  });

  test('readAll fails only: entries saved with save() are erased anyway AND erase throws', () async {
    final keyId1 = await cipher.keyId(k1);
    await store.save('user1', k1);
    fake.failRead = (_, _) => true;
    await expectLater(
      () async => await store.eraseAnyPersonsKey(),
      keyStoreError,
    );
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
      isNull,
    );
    expectOthersKept();
  });

  test('same as above with a NEW SecureBackupKeyStore object', () async {
    final keyId1 = await cipher.keyId(k1);
    await store.save('user1', k1);
    fake.failRead = (_, _) => true;
    final newStore = SecureBackupKeyStore(cipher);
    await expectLater(
      () async => await newStore.eraseAnyPersonsKey(),
      keyStoreError,
    );
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
      isNull,
    );
    expectOthersKept();
  });

  test(
    'fake.failDelete = (_, _) => true: erase throws keyStore and entries stay',
    () async {
      final keyId1 = await cipher.keyId(k1);
      await store.save('user1', k1);
      fake.failDelete = (_, _) => true;
      await expectLater(
        () async => await store.eraseAnyPersonsKey(),
        keyStoreError,
      );
      expect(
        fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
        isNotNull,
      );
      expectOthersKept();
    },
  );

  test('failDelete for ONE entry name only: the other backup entries are erased, and erase throws', () async {
    final keyId1 = await cipher.keyId(k1);
    final keyId2 = await cipher.keyId(k2);
    await store.save('user1', k1);
    await store.save('user1', k2);
    fake.failDelete = (group, key) =>
        key == 'sis.backup.key.user1.${bytesToHex(keyId1)}';
    await expectLater(
      () async => await store.eraseAnyPersonsKey(),
      keyStoreError,
    );
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
      isNotNull,
    );
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId2)}'),
      isNull,
    );
    expectOthersKept();
  });

  test('after the failed erase of rule 3, set failRead back to false and erase again', () async {
    final keyId1 = await cipher.keyId(k1);
    await store.save('user1', k1);
    fake.failRead = (_, _) => true;
    await expectLater(
      () async => await store.eraseAnyPersonsKey(),
      keyStoreError,
    );
    fake.failRead = (_, _) => false;
    await store.eraseAnyPersonsKey();
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
      isNull,
    );
    expectOthersKept();
  });

  test('tampered name list: after one save, get v = (await SharedPreferences.getInstance()).get(\'sis.backup.key.names\'); if v is List use setStringList(..,[\'sis.store.key\',\'sis.admin.panels\']) else setString(..,\'sis.store.key\'). Then erase: the other app entries are still there.', () async {
    final keyId1 = await cipher.keyId(k1);
    await store.save('user1', k1);
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.get('sis.backup.key.names');
    if (v is List) {
      await prefs.setStringList('sis.backup.key.names', [
        'sis.store.key',
        'sis.admin.panels',
      ]);
    } else {
      await prefs.setString('sis.backup.key.names', 'sis.store.key');
    }
    await store.eraseAnyPersonsKey();
    expect(
      fake.get(null, 'sis.backup.key.user1.${bytesToHex(keyId1)}'),
      isNull,
    );
    expectOthersKept();
  });

  test('the text of every thrown error contains none of \'AEADBadTagException\',\'refused\',\'-25308\',\'-25300\', base64 of the key', () async {
    await store.save('user1', k1);
    fake.failRead = (_, _) => true;
    try {
      await store.eraseAnyPersonsKey();
      fail('erase did not throw');
    } catch (e) {
      expect(e, isA<BackupException>());
      final msg = e.toString();
      expect(msg, isNot(contains('AEADBadTagException')));
      expect(msg, isNot(contains('refused')));
      expect(msg, isNot(contains('-25308')));
      expect(msg, isNot(contains('-25300')));
      expect(msg, isNot(contains(base64Encode(k1))));
    }
  });
}

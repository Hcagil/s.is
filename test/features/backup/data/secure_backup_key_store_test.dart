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

  Future<String> name(String u, Uint8List k) async =>
      'sis.backup.key.$u.${bytesToHex(await cipher.keyId(k))}';

  Future<Uint8List> id(Uint8List k) => cipher.keyId(k);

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
    isA<BackupException>().having(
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

  test('read of an empty store is null and fake.changes is empty', () async {
    final keyId = await id(k1);
    expect(await store.read('a', keyId), isNull);
    expect(fake.changes, isEmpty);
    expectOthersKept();
  });

  test('save and read with others aside', () async {
    await store.save('a', k1);
    final keyName = await name('a', k1);
    expect(fake.get(null, keyName), isNotNull);
    final newStore = SecureBackupKeyStore(cipher);
    final keyId = await id(k1);
    expect(await newStore.read('a', keyId), isNotNull);
    expect(await store.read('b', keyId), isNull);
    expectOthersKept();
  });

  test('read and delete with Uint8List(0), (15), (17), (32) throw', () async {
    for (final len in [0, 15, 17, 32]) {
      final keyId = Uint8List(len);
      await expectLater(
        () async => await store.read('a', keyId),
        keyStoreError,
      );
      await expectLater(
        () async => await store.delete('a', keyId),
        keyStoreError,
      );
    }
    expectOthersKept();
  });

  test('invalid values cause read to throw and value unchanged', () async {
    final badValues = ['', 'garbage', '{', '[]', '{}', 'null'];
    for (final v in badValues) {
      fake.put(null, await name('a', k1), v);
      await expectLater(
        () async => await store.read('a', await id(k1)),
        keyStoreError,
      );
      expect(fake.get(null, await name('a', k1)), v);
    }
    expectOthersKept();
  });

  test('copy raw value to name(b,k1) causes read to throw', () async {
    await store.save('a', k1);
    final raw = fake.get(null, await name('a', k1)) as String;
    fake.put(null, await name('b', k1), raw);
    await expectLater(
      () async => await store.read('b', await id(k1)),
      keyStoreError,
    );
    expectOthersKept();
  });

  test('copy raw value to name(a,k2) causes read to throw', () async {
    await store.save('a', k1);
    final raw = fake.get(null, await name('a', k1)) as String;
    fake.put(null, await name('a', k2), raw);
    await expectLater(
      () async => await store.read('a', await id(k2)),
      keyStoreError,
    );
    expectOthersKept();
  });

  test('modify JSON value to use k2 causes read to throw', () async {
    await store.save('a', k1);
    final raw = fake.get(null, await name('a', k1)) as String;
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final key = map.entries.firstWhere((e) => e.value == base64Encode(k1)).key;
    map[key] = base64Encode(k2);
    fake.put(null, await name('a', k1), jsonEncode(map));
    await expectLater(
      () async => await store.read('a', await id(k1)),
      keyStoreError,
    );
    expectOthersKept();
  });

  test('truncated raw value causes read to throw and error message not contain key', () async {
    await store.save('a', k1);
    final raw = fake.get(null, await name('a', k1)) as String;
    fake.put(null, await name('a', k1), raw.substring(0, raw.length - 2));
    await expectLater(
      () async => await store.read('a', await id(k1)),
      keyStoreError,
    );
    Object? e;
    try {
      await store.read('a', await id(k1));
    } catch (x) {
      e = x;
    }
    expect(e, isNotNull);
    expect(e.toString(), isNot(contains(base64Encode(k1).substring(0, 16))));
    expect(e.toString(), isNot(contains('FormatException')));
    expectOthersKept();
  });

  test(
    'save k1 then k2 for same user, both read back, re-save k1 fine',
    () async {
      await store.save('a', k1);
      await store.save('a', k2);
      expect(await store.read('a', await id(k1)), isNotNull);
      expect(await store.read('a', await id(k2)), isNotNull);
      await store.save('a', k1);
      expect(await store.read('a', await id(k1)), isNotNull);
      expectOthersKept();
    },
  );

  test(
    'fake.put garbage at name(a,k1) causes save to throw and value stays',
    () async {
      fake.put(null, await name('a', k1), 'garbage');
      await expectLater(() async => await store.save('a', k1), keyStoreError);
      expect(fake.get(null, await name('a', k1)), 'garbage');
      expectOthersKept();
    },
  );

  test('delete k1 leaves k2', () async {
    await store.save('a', k1);
    await store.save('a', k2);
    await store.delete('a', await id(k1));
    expect(await store.read('a', await id(k1)), isNull);
    expect(await store.read('a', await id(k2)), isNotNull);
    expectOthersKept();
  });

  test(
    'failRead all true: read throws, save throws, value unchanged',
    () async {
      fake.put(null, await name('a', k1), 'garbage');
      fake.failRead = (_, _) => true;
      await expectLater(
        () async => await store.read('a', await id(k1)),
        keyStoreError,
      );
      await expectLater(() async => await store.save('a', k1), keyStoreError);
      expect(fake.get(null, await name('a', k1)), 'garbage');
      expectOthersKept();
    },
  );

  test('failWrite true: save throws and value remains null', () async {
    fake.failWrite = (_, _) => true;
    await expectLater(() async => await store.save('a', k1), keyStoreError);
    expect(fake.get(null, await name('a', k1)), isNull);
    expectOthersKept();
  });

  test('a change to any single field of the entry makes read throw', () async {
    await store.save('a', k1);
    final n = await name('a', k1);
    final raw = fake.get(null, n)!;
    final fields = (jsonDecode(raw) as Map<String, dynamic>).keys.toList();
    expect(fields.length, 4);
    for (final f in fields) {
      for (final remove in [false, true]) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        if (remove) {
          m.remove(f);
        } else {
          final v = m[f];
          m[f] = v is int
              ? v + 1
              : '${(v as String).substring(0, 1) == 'A' ? 'B' : 'A'}${v.substring(1)}';
        }
        final changed = jsonEncode(m);
        fake.put(null, n, changed);
        await expectLater(
          () async => await store.read('a', await id(k1)),
          throwsA(isA<BackupException>()),
          reason: 'field $f remove $remove',
        );
        expect(fake.get(null, n), changed);
      }
    }
  });
  test('a failing platform read or write is kind keyStore', () async {
    final ks = throwsA(
      isA<BackupException>().having(
        (e) => e.kind,
        'kind',
        BackupFailureKind.keyStore,
      ),
    );
    fake.failWrite = (_, _) => true;
    await expectLater(() async => await store.save('a', k1), ks);
    fake.failWrite = (_, _) => false;
    await store.save('a', k1);
    fake.failRead = (_, _) => true;
    await expectLater(() async => await store.read('a', await id(k1)), ks);
  });
  test('an entry with a 31 byte key under its own key id is refused', () async {
    await store.save('a', k1);
    final raw = fake.get(null, await name('a', k1))!;
    final short = Uint8List.fromList(k1.sublist(0, 31));
    final idShort = await cipher.keyId(short);
    final id1 = await cipher.keyId(k1);
    final changed = raw
        .replaceAll(base64Encode(k1), base64Encode(short))
        .replaceAll(base64Encode(id1), base64Encode(idShort))
        .replaceAll(bytesToHex(id1), bytesToHex(idShort));
    fake.put(null, 'sis.backup.key.a.${bytesToHex(idShort)}', changed);
    await expectLater(
      () async => await store.read('a', idShort),
      throwsA(isA<BackupException>()),
    );
  });
  test('a key field that is not base64 text is a BackupException', () async {
    await store.save('a', k1);
    final n = await name('a', k1);
    final raw = fake.get(null, n)!;
    for (final bad in ['5', 'true', '"!!!"', '""']) {
      fake.put(null, n, raw.replaceAll('"${base64Encode(k1)}"', bad));
      await expectLater(
        () async => await store.read('a', await id(k1)),
        throwsA(isA<BackupException>()),
        reason: bad,
      );
    }
  });
  test('options on Android and iOS', () async {
    await store.save('a', k1);
    await store.read('a', await id(k1));
    await store.delete('a', await id(k1));
    for (final call in fake.calls) {
      expect(call.options['resetOnError'], equals('false'));
    }

    fake = SecureChannelFake()..install(platform: TargetPlatform.iOS);
    store = SecureBackupKeyStore(cipher);
    await store.save('a', k1);
    await store.read('a', await id(k1));
    await store.delete('a', await id(k1));
    for (final call in fake.calls) {
      expect(call.options['accessibility'], equals('first_unlock_this_device'));
    }
  });
}

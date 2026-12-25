import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/domain/backup.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';

import '../../../support/secure_channel_fake.dart';

void main() {
  const entryName = 'sis.backup.key';
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore store;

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

  setUp(() {
    fake = SecureChannelFake()..install();
    store = SecureBackupKeyStore();
    for (final e in others.entries) {
      fake.put(null, e.key, e.value);
    }
  });

  test('save then read returns key and keeps others', () async {
    await store.save('a', k1);
    final read = await store.read('a');
    expect(read, k1);
    expectOthersKept();
  });

  test(
    'failing read after save throws keyStoreError and keeps entry',
    () async {
      await store.save('a', k1);
      final saved = fake.get(null, entryName);
      fake.failRead = (_, __) => true;

      await expectLater(() async => await store.read('a'), keyStoreError);
      await expectLater(() async => await store.save('a', k2), keyStoreError);
      await expectLater(() async => await store.delete('a'), keyStoreError);

      expect(fake.get(null, entryName), saved);
      expectOthersKept();
    },
  );

  test('failing write throws keyStoreError', () async {
    fake.failWrite = (_, __) => true;
    await expectLater(() async => await store.save('a', k1), keyStoreError);
    expect(fake.get(null, entryName), isNull);
    expectOthersKept();
  });

  test('failing delete throws keyStoreError and keeps entry', () async {
    await store.save('a', k1);
    final saved = fake.get(null, entryName);
    fake.failDelete = (_, __) => true;

    await expectLater(() async => await store.delete('a'), keyStoreError);
    await expectLater(
      () async => await store.eraseAnyPersonsKey(),
      keyStoreError,
    );

    expect(fake.get(null, entryName), saved);
    expectOthersKept();
  });

  test('delete removes only the backup entry', () async {
    await store.save('a', k1);
    await store.delete('a');
    expect(fake.get(null, entryName), isNull);
    expectOthersKept();
  });

  test('eraseAnyPersonsKey removes another person\'s entry', () async {
    await store.save('a', k1);
    await store.eraseAnyPersonsKey();
    expect(fake.get(null, entryName), isNull);
    expectOthersKept();
  });

  test('eraseAnyPersonsKey removes an unreadable entry', () async {
    fake.put(null, entryName, 'garbage');
    await store.eraseAnyPersonsKey();
    expect(fake.get(null, entryName), isNull);
    expectOthersKept();
  });

  test('eraseAnyPersonsKey works when reading is broken', () async {
    fake.put(null, entryName, 'garbage');
    fake.failRead = (_, __) => true;
    await store.eraseAnyPersonsKey();
    expect(fake.get(null, entryName), isNull);
    expectOthersKept();
  });

  test(
    'delete on an unreadable entry throws other kind and keeps entry',
    () async {
      fake.put(null, entryName, 'garbage');
      await expectLater(
        () async => await store.delete('a'),
        throwsA(
          isA<BackupException>().having(
            (e) => e.kind,
            'kind',
            BackupFailureKind.other,
          ),
        ),
      );
      expect(fake.get(null, entryName), 'garbage');
      expectOthersKept();
    },
  );

  test('delete on a newer entry throws other kind and keeps entry', () async {
    fake.put(null, entryName, '{"v":99,"u":"a","k":"AAAA"}');
    await expectLater(
      () async => await store.delete('a'),
      throwsA(
        isA<BackupException>().having(
          (e) => e.kind,
          'kind',
          BackupFailureKind.other,
        ),
      ),
    );
    expect(fake.get(null, entryName), '{"v":99,"u":"a","k":"AAAA"}');
    expectOthersKept();
  });
}

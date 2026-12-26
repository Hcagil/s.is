import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';
import 'package:sis/features/backup/domain/backup.dart';

import '../../../support/secure_channel_fake.dart';

void main() {
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore store;

  setUp(() {
    fake = SecureChannelFake()..install();
    store = SecureBackupKeyStore();
  });

  test('1. empty store reads null and writes nothing', () async {
    expect(await store.read('a'), isNull);
    expect(fake.changes.isEmpty, isTrue);
  });

  test('2. saved key is read back by a NEW SecureBackupKeyStore', () async {
    await store.save('a', k1);
    expect(fake.items[null]!.length, 1);
    expect(fake.items[null]!['sis.backup.key'], isNotNull);

    final newStore = SecureBackupKeyStore();
    expect(await newStore.read('a'), equals(k1));
  });

  test(
    '3. another user reads null; no write or delete from that read',
    () async {
      await store.save('a', k1);
      final before = fake.changes.length;
      expect(await store.read('b'), isNull);
      expect(fake.changes.length, before);
    },
  );

  test(
    '4. empty user id: read returns null, save throws, entry unchanged',
    () async {
      await store.save('a', k1);
      expect(await store.read(''), isNull);
      await expectLater(store.save('', k2), throwsA(isA<BackupException>()));
      expect(fake.items[null]!['sis.backup.key'], isNotNull);
    },
  );

  test('5. damaged entry causes read to throw', () async {
    final badValues = [
      '',
      'garbage',
      '{',
      '[]',
      '{}',
      'null',
      '{"v":1,"u":"a","k":"!!!"}',
    ];
    for (final bad in badValues) {
      fake.put(null, 'sis.backup.key', bad);
      await expectLater(store.read('a'), throwsA(isA<BackupException>()));
      expect(fake.get(null, 'sis.backup.key'), equals(bad));
      expect(fake.changes.isEmpty, isTrue);
    }
  });

  test('6. truncated real entry error does not quote it', () async {
    await store.save('a', k1);
    final raw = fake.get(null, 'sis.backup.key')!;
    final truncated = raw.substring(0, raw.length - 2);
    fake.put(null, 'sis.backup.key', truncated);
    try {
      await store.read('a');
      fail('Expected exception');
    } catch (e) {
      final storedK = jsonDecode(raw)['k'] as String;
      final snippet = storedK.substring(0, 16);
      expect(e.toString(), isNot(contains(snippet)));
      expect(e.toString(), isNot(contains('FormatException')));
    }
  });

  test('7. failing storage read', () async {
    await store.save('a', k1);
    final raw = fake.get(null, 'sis.backup.key')!;
    fake.failRead = (_, _) => true;
    final before = fake.changes.length;
    await expectLater(store.read('a'), throwsA(anything));
    await expectLater(store.save('a', k2), throwsA(anything));
    expect(fake.get(null, 'sis.backup.key'), equals(raw));
    expect(fake.changes.length, before);

    fake.failRead = (_, _) => false;
    expect(await store.read('a'), equals(k1));
  });

  test('8. failing write', () async {
    fake.failWrite = (_, _) => true;
    await expectLater(store.save('a', k1), throwsA(anything));
    expect(await store.read('a'), isNull);
  });

  test('9. second different key of same user is refused', () async {
    await store.save('a', k1);
    await expectLater(store.save('a', k2), throwsA(isA<BackupException>()));
    expect(await store.read('a'), equals(k1));
    await store.save('a', k1); // same key again
    expect(await store.read('a'), equals(k1));
  });

  test('10. delete', () async {
    await store.save('a', k1);
    await store.delete('b');
    expect(await store.read('a'), equals(k1));
    await store.delete('a');
    expect(await store.read('a'), isNull);
  });

  test('11. options on Android and iOS', () async {
    // Android defaults
    await store.save('a', k1);
    await store.read('a');
    await store.delete('a');
    for (final call in fake.calls) {
      expect(call.options['resetOnError'], equals('false'));
    }

    // iOS specific
    fake = SecureChannelFake()..install(platform: TargetPlatform.iOS);
    store = SecureBackupKeyStore();
    await store.save('a', k1);
    await store.read('a');
    await store.delete('a');
    for (final call in fake.calls) {
      expect(call.options['accessibility'], equals('first_unlock_this_device'));
    }
  });
}

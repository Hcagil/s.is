import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';

import '../../../support/secure_channel_fake.dart';

void main() {
  const entryName = 'sis.backup.key';
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore store;

  setUp(() {
    fake = SecureChannelFake()..install();
    store = SecureBackupKeyStore();
  });

  test('two saves at once keep one key and refuse the other', () async {
    final results = await Future.wait([
      store.save('a', k1).then((_) => true).catchError((_) => false),
      store.save('a', k2).then((_) => true).catchError((_) => false),
    ]);

    expect(
      results.where((r) => r).length,
      1,
      reason: 'exactly one save may succeed',
    );

    final winner = results[0] ? k1 : k2;
    expect(await store.read('a'), winner);

    // The first save should be the winner
    expect(results[0], isTrue);
  });

  test(
    'delete for another person leaves an entry that cannot be read',
    () async {
      fake.put(null, entryName, 'garbage');

      try {
        await store.delete('b');
      } catch (_) {}

      expect(fake.get(null, entryName), 'garbage');
    },
  );

  test(
    'delete for another person leaves a newer entry of someone else',
    () async {
      fake.put(null, entryName, '{"v":99,"u":"a","k":"AAAA"}');

      try {
        await store.delete('b');
      } catch (_) {}

      expect(fake.get(null, entryName), '{"v":99,"u":"a","k":"AAAA"}');
    },
  );
}

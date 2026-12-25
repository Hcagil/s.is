import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/backup/data/secure_backup_key_store.dart';

import '../../../support/secure_channel_fake.dart';

void main() {
  const entryName = 'sis.backup.key';
  final k1 = Uint8List.fromList(List.generate(32, (i) => i));
  final k2 = Uint8List.fromList(List.generate(32, (i) => i + 100));

  late SecureChannelFake fake;
  late SecureBackupKeyStore a;
  late SecureBackupKeyStore b;

  setUp(() {
    fake = SecureChannelFake()..install();
    a = SecureBackupKeyStore();
    b = SecureBackupKeyStore();
  });

  test('two objects save at once, the first key is never lost', () async {
    final results = await Future.wait([
      a.save('a', k1).then((_) => true).catchError((_) => false),
      b.save('a', k2).then((_) => true).catchError((_) => false),
    ]);

    expect(results, [true, false]);

    final stored = await a.read('a');
    expect(stored, k1);
    expect(await b.read('a'), k1);
  });

  test('delete on one then save on the other, at once', () async {
    await a.save('a', k1);
    await Future.wait([a.delete('a'), b.save('a', k2)]);
    expect(await a.read('a'), k2);
    expect(await b.read('a'), k2);
  });

  test('save on one then erase on the other, at once', () async {
    await Future.wait([a.save('a', k1), b.eraseAnyPersonsKey()]);
    expect(fake.get(null, entryName), isNull);
  });

  test('erase then save at once', () async {
    await a.save('a', k1);
    await Future.wait([a.eraseAnyPersonsKey(), b.save('a', k2)]);
    expect(await a.read('a'), k2);
    expect(await b.read('a'), k2);
  });

  test('a failed call does not block the next', () async {
    fake.failWrite = (_, __) => true;
    await expectLater(a.save('a', k1), throwsA(anything));
    fake.failWrite = (_, __) => false;
    await b.save('a', k2);
    expect(await a.read('a'), k2);
    expect(await b.read('a'), k2);
  });
}

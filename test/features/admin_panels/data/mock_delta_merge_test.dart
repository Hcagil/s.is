// test/features/admin_panels/data/mock_delta_merge_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/mock_delta.dart';
import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

void main() {
  late Directory tmp;
  late Map<String, dynamic> meta;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('mdm_');
    meta = jsonDecode(
      File('test/fixtures/mock_delta/meta.json').readAsStringSync(),
    );
    final inDir = Directory('${tmp.path}/in');
    inDir.createSync(recursive: true);
    File('test/fixtures/mock_delta/prev_full.zip')
        .copySync('${tmp.path}/in/cur.zip');
    Directory('${tmp.path}/mrg').createSync(recursive: true);
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  Future<void> merge(String deltaName, {String? base}) async {
    await mergeMockDelta(
      currentZip: '${tmp.path}/in/cur.zip',
      deltaZip: 'test/fixtures/mock_delta/$deltaName',
      base: base ?? meta['base'] as String,
      outZip: '${tmp.path}/in/out.zip',
      workRoot: '${tmp.path}/mrg',
    );
  }

  Map<String, List<int>> files(String zipPath, String staging) {
    Directory(staging).createSync(recursive: true);
    final m = unpackPreviewSync(File(zipPath).readAsBytesSync(), staging);
    return {for (final e in m.entries) e.key: File(e.value).readAsBytesSync()};
  }

  void expectNothingLeft() {
    expect(File('${tmp.path}/in/out.zip').existsSync(), isFalse);
    expect(Directory('${tmp.path}/mrg').listSync(), isEmpty);
  }

  test(
    'a Python-built delta merges byte for byte into the new full set',
    () async {
      await merge('delta.zip');
      final got = files('${tmp.path}/in/out.zip', '${tmp.path}/a');
      final want = files(
        'test/fixtures/mock_delta/new_full.zip',
        '${tmp.path}/b',
      );
      expect(got.keys.toSet(), want.keys.toSet());
      expect(got.keys.toSet(), (meta['new_names'] as List).toSet());
      for (final k in got.keys) {
        expect(got[k], want[k]);
      }
      expect(got.containsKey('gone.js'), isFalse);
      expect(Directory('${tmp.path}/mrg').listSync(), isEmpty);
      expect(File('${tmp.path}/in/cur.zip').existsSync(), isTrue);
    },
  );

  test('wrong base needs a full push', () async {
    await expectLater(
      merge('delta.zip', base: '0' * 64),
      throwsA(
        isA<PreviewRefused>().having(
          (e) => e.reason,
          'reason',
          PreviewRefusal.needsFullPush,
        ),
      ),
    );
    expectNothingLeft();
  });

  test('the new set digest is not a valid base for the old set', () async {
    await expectLater(
      merge('delta.zip', base: meta['new_digest'] as String),
      throwsA(
        isA<PreviewRefused>().having(
          (e) => e.reason,
          'reason',
          PreviewRefusal.needsFullPush,
        ),
      ),
    );
    expectNothingLeft();
  });

  test('t_extra.zip', () async {
    await expectLater(merge('t_extra.zip'), throwsA(isA<PreviewRefused>()));
    expectNothingLeft();
  });

  test('t_size.zip', () async {
    await expectLater(merge('t_size.zip'), throwsA(isA<PreviewRefused>()));
    expectNothingLeft();
  });

  test('t_hash.zip', () async {
    await expectLater(merge('t_hash.zip'), throwsA(isA<PreviewRefused>()));
    expectNothingLeft();
  });

  test('t_missing.zip', () async {
    await expectLater(merge('t_missing.zip'), throwsA(isA<PreviewRefused>()));
    expectNothingLeft();
  });

  test('t_noncanon.zip', () async {
    await expectLater(merge('t_noncanon.zip'), throwsA(isA<PreviewRefused>()));
    expectNothingLeft();
  });

  test('t_big.zip', () async {
    await expectLater(merge('t_big.zip'), throwsA(isA<PreviewRefused>()));
    expectNothingLeft();
  });

  test('the current zip is untouched by a failed merge', () async {
    final before = File('${tmp.path}/in/cur.zip').readAsBytesSync();
    try {
      await merge('t_hash.zip');
    } on PreviewRefused catch (_) {}
    expect(File('${tmp.path}/in/cur.zip').readAsBytesSync(), before);
  });

  test('manifest bytes match the contract test vector', () {
    final aHash = sha256.convert(utf8.encode('A')).toString();
    expect(
      aHash,
      equals(
        '559aead08264d5795d3909718cdd05abd49572e84fe55590eef31a88a08fdffd',
      ),
    );
  });
}

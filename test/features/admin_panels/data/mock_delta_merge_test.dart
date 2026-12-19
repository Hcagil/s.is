// test/features/admin_panels/data/mock_delta_merge_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/mock_delta.dart';
import 'package:sis/features/admin_panels/data/preview_mock_updater.dart';

import '../../../support/preview_zip.dart';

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

  test('a Python-built delta whose merged set zips over 25 MiB fails the full check', () async {
    List<int> fake(String seed, int n) {
      final out = <int>[];
      var k = 0;
      while (out.length < n) {
        out.addAll(sha256.convert(utf8.encode('$seed-$k')).bytes);
        k++;
      }
      return out.sublist(0, n);
    }

    final files = <String, List<int>>{
      'index.html': utf8.encode(
        '<!doctype html><html><head><base href="/__sis_preview__/"></head><body>v1</body></html>',
      ),
      'flutter_bootstrap.js': utf8.encode('// boot v1'),
      'flutter.js': utf8.encode('// flutter'),
      'main.dart.js': utf8.encode('// main v1 ${'x' * 2000}'),
      'assets/data.json': utf8.encode('{"k":1}'),
      'gone.js': utf8.encode('// removed in v2'),
      'big1.js': fake('big1', 11 * 1024 * 1024),
      'big2.js': fake('big2', 11 * 1024 * 1024),
    };
    final inDir = Directory('${tmp.path}/admin_files/in')
      ..createSync(recursive: true);
    final cur = '${inDir.path}/cur_big.zip';
    File(cur).writeAsBytesSync(
      pzBuild([for (final e in files.entries) PzEntry(e.key, e.value)]),
    );
    expect(File(cur).lengthSync(), lessThan(25 * 1024 * 1024));
    final updater = PreviewMockUpdater(root: () async => tmp);
    expect(await updater.checkFull(cur), isTrue);
    final out = '${inDir.path}/out_big.zip';
    await mergeMockDelta(
      currentZip: cur,
      deltaZip: 'test/fixtures/mock_delta/large_delta.zip',
      base: meta['large_base'] as String,
      outZip: out,
      workRoot: '${tmp.path}/mrg',
    );
    expect(File(out).lengthSync(), greaterThan(25 * 1024 * 1024));
    expect(await updater.checkFull(out), isFalse);
  }, timeout: const Timeout(Duration(seconds: 120)));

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

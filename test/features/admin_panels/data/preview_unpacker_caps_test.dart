import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import '../../../support/preview_zip.dart';

void main() {
  late Directory root;
  late String staging;
  setUp(() {
    root = Directory.systemTemp.createTempSync('pv_');
    staging = '${root.path}/stage';
    Directory(staging).createSync();
  });
  tearDown(() => root.deleteSync(recursive: true));

  List<PzEntry> base() => [
    PzEntry('index.html', [1, 2, 3]),
    PzEntry('flutter_bootstrap.js', [1, 2, 3]),
    PzEntry('flutter.js', [1, 2, 3]),
    PzEntry('main.dart.js', [1, 2, 3]),
  ];

  Matcher refused(PreviewRefusal r) =>
      throwsA(isA<PreviewRefused>().having((e) => e.reason, 'reason', r));

  const mib = 1024 * 1024;

  test('64 files accepted', () {
    final entries = base() + List.generate(60, (i) => PzEntry('f/n$i.js', [1]));
    final zip = pzBuild(entries);
    expect(() => unpackPreviewSync(zip, staging), returnsNormally);
  });

  test('65 files refused', () {
    final entries = base() + List.generate(61, (i) => PzEntry('f/n$i.js', [1]));
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      refused(PreviewRefusal.tooMany),
    );
  });

  test('file of exactly 12 MiB accepted', () {
    final entries =
        base() + [PzEntry('big.bin', List.filled(12 * mib, 0), method: 8)];
    final zip = pzBuild(entries);
    final result = unpackPreviewSync(zip, staging);
    final file = File(result['big.bin']!);
    expect(file.lengthSync(), 12 * mib);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('file of 12 MiB + 1 refused', () {
    final entries =
        base() + [PzEntry('big.bin', List.filled(12 * mib + 1, 0), method: 8)];
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      refused(PreviewRefusal.tooBig),
    );
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('total exactly 32 MiB accepted', () {
    final entries =
        base() +
        [
          PzEntry('a.bin', List.filled(12 * mib, 0), method: 8),
          PzEntry('b.bin', List.filled(12 * mib, 0), method: 8),
          PzEntry('c.bin', List.filled(8 * mib - 12, 0), method: 8),
        ];
    final zip = pzBuild(entries);
    expect(() => unpackPreviewSync(zip, staging), returnsNormally);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('total 32 MiB + 1 refused', () {
    final entries =
        base() +
        [
          PzEntry('a.bin', List.filled(12 * mib, 0), method: 8),
          PzEntry('b.bin', List.filled(12 * mib, 0), method: 8),
          PzEntry('c.bin', List.filled(8 * mib - 11, 0), method: 8),
        ];
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      refused(PreviewRefusal.tooBig),
    );
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('lying header refused', () {
    final entries =
        base() +
        [
          PzEntry(
            'lie.bin',
            List.filled(13 * mib, 0),
            method: 8,
            claimedUncompressed: 100,
          ),
        ];
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      throwsA(isA<PreviewRefused>()),
    );
    final files = root
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.bin'));
    for (final f in files) {
      expect(f.lengthSync(), lessThanOrEqualTo(12 * mib));
    }
  }, timeout: const Timeout(Duration(seconds: 120)));
}

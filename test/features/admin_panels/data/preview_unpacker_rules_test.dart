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

  test('good bundle', () {
    final entries = List<PzEntry>.from(base())
      ..add(PzEntry('assets/fonts/a.otf', [9]))
      ..add(PzEntry('canvaskit/c.wasm', List.filled(5000, 7), method: 8));
    final zip = pzBuild(entries);
    final result = unpackPreviewSync(zip, staging);

    expect(
      result.keys.toSet(),
      equals({
        'index.html',
        'flutter_bootstrap.js',
        'flutter.js',
        'main.dart.js',
        'assets/fonts/a.otf',
        'canvaskit/c.wasm',
      }),
    );

    for (final e in entries) {
      final path = result[e.name]!;
      expect(path.startsWith('$staging/'), isTrue);
      expect(File(path).readAsBytesSync(), equals(e.data));
    }
  });

  test('bad names refused (badName)', () {
    final badNames = [
      '../x.js',
      'a/../../x.js',
      '/abs.js',
      'C:x.js',
      r'a\b.js',
      'a//b.js',
      './a.js',
      'a/./b.js',

      '%2e%2e/x.js',
      'a%2fb.js',
      '${'a' * 197}.png',
      'a/b/c/d/e/f/g/h/i.js',
    ];

    for (final name in badNames) {
      final entries = List<PzEntry>.from(base())..add(PzEntry(name, [1]));
      final zip = pzBuild(entries);
      expect(
        () => unpackPreviewSync(zip, staging),
        refused(PreviewRefusal.badName),
      );
      expect(File('${root.path}/x.js').existsSync(), isFalse);
      expect(root.listSync().map((f) => f.path).toSet(), equals({staging}));
    }

    final lastBuild = List<PzEntry>.from(base())
      ..add(PzEntry('.last_build_id', [1]));
    expect(
      () => unpackPreviewSync(pzBuild(lastBuild), staging),
      throwsA(isA<PreviewRefused>()),
    );
    // rawName with NUL byte
    final entries = List<PzEntry>.from(base())
      ..add(PzEntry('x', [1], rawName: [97, 0, 98, 46, 106, 115]));
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      refused(PreviewRefusal.badName),
    );
  });

  test('extensions', () {
    const goodExts = [
      'html',
      'js',
      'wasm',
      'json',
      'bin',
      'ttf',
      'otf',
      'woff2',
      'png',
      'webp',
      'frag',
    ];
    const badExts = ['svg', 'HTML', 'map', 'exe', '', 'js.exe'];

    for (final ext in goodExts) {
      final entries = List<PzEntry>.from(base())..add(PzEntry('x/a.$ext', [1]));
      final zip = pzBuild(entries);
      expect(() => unpackPreviewSync(zip, staging), returnsNormally);
    }

    for (final ext in badExts) {
      final entries = List<PzEntry>.from(base())..add(PzEntry('x/a.$ext', [1]));
      final zip = pzBuild(entries);
      expect(
        () => unpackPreviewSync(zip, staging),
        refused(PreviewRefusal.badExtension),
      );
    }

    final serviceWorkerNames = [
      'flutter_service_worker.js',
      'x/worklet.js',
      'x/my_service_worker.js',
    ];
    for (final name in serviceWorkerNames) {
      final entries = List<PzEntry>.from(base())..add(PzEntry(name, [1]));
      final zip = pzBuild(entries);
      expect(
        () => unpackPreviewSync(zip, staging),
        throwsA(isA<PreviewRefused>()),
      );
    }
  });

  test('directory entries skipped', () {
    final entries = List<PzEntry>.from(base())..add(PzEntry('assets/', []));
    final zip = pzBuild(entries);
    final result = unpackPreviewSync(zip, staging);
    expect(result.containsKey('assets/'), isFalse);
    expect(result.keys.length, equals(4));
  });

  test('symlink refused', () {
    final entries = List<PzEntry>.from(base())
      ..add(PzEntry('x/link.js', [105], externalAttrs: 0xA1FF << 16));
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      refused(PreviewRefusal.notRegular),
    );

    // regular file with unix attrs ok
    final entries2 = List<PzEntry>.from(base())
      ..add(PzEntry('x/regular.js', [105], externalAttrs: 0x81A4 << 16));
    final zip2 = pzBuild(entries2);
    expect(() => unpackPreviewSync(zip2, staging), returnsNormally);
  });

  test('duplicates', () {
    final entries = List<PzEntry>.from(base())
      ..addAll([
        PzEntry('x/a.js', [1]),
        PzEntry('x/a.js', [2]),
      ]);
    final zip = pzBuild(entries);
    expect(
      () => unpackPreviewSync(zip, staging),
      refused(PreviewRefusal.duplicate),
    );

    final entries2 = List<PzEntry>.from(base())
      ..addAll([
        PzEntry('Assets/a.js', [1]),
        PzEntry('assets/a.js', [2]),
      ]);
    final zip2 = pzBuild(entries2);
    expect(
      () => unpackPreviewSync(zip2, staging),
      refused(PreviewRefusal.duplicate),
    );
  });

  test('missing required', () {
    final required = [
      'index.html',
      'flutter_bootstrap.js',
      'flutter.js',
      'main.dart.js',
    ];
    for (final missing in required) {
      final entries = List<PzEntry>.from(base())
        ..removeWhere((e) => e.name == missing);
      final zip = pzBuild(entries);
      expect(
        () => unpackPreviewSync(zip, staging),
        refused(PreviewRefusal.missingRequired),
      );
    }
  });

  test('corrupt', () {
    expect(
      () => unpackPreviewSync(Uint8List.fromList([1, 2, 3, 4, 5]), staging),
      refused(PreviewRefusal.badZip),
    );
    expect(
      () => unpackPreviewSync(Uint8List(0), staging),
      refused(PreviewRefusal.badZip),
    );
    final validZip = pzBuild(base());
    expect(
      () =>
          unpackPreviewSync(validZip.sublist(0, validZip.length - 10), staging),
      refused(PreviewRefusal.badZip),
    );
  });

  test('encrypted and unknown method', () {
    final entriesEnc = List<PzEntry>.from(base())
      ..add(PzEntry('x/a.js', [1], flags: 1));
    final zipEnc = pzBuild(entriesEnc);
    expect(
      () => unpackPreviewSync(zipEnc, staging),
      refused(PreviewRefusal.encrypted),
    );

    final entriesMeth = List<PzEntry>.from(base())
      ..add(PzEntry('x/a.js', [1], method: 12));
    final zipMeth = pzBuild(entriesMeth);
    expect(
      () => unpackPreviewSync(zipMeth, staging),
      refused(PreviewRefusal.method),
    );
  });
}

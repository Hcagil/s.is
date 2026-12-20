import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import '../../../support/preview_zip.dart';

void main() {
  late Directory root;
  late Directory viewRoot;

  setUp(() {
    root = Directory.systemTemp.createTempSync('pv_');
    viewRoot = Directory('${root.path}/view')..createSync();
  });

  tearDown(() => root.deleteSync(recursive: true));

  List<PzEntry> base() => [
    PzEntry('index.html', [1, 2, 3]),
    PzEntry('flutter_bootstrap.js', [1, 2, 3]),
    PzEntry('flutter.js', [1, 2, 3]),
    PzEntry('main.dart.js', [1, 2, 3]),
  ];

  List<PzEntry> withExtra(PzEntry e) => [...base(), e];

  Future<String> writeZip(String name, List<PzEntry> entries) async {
    final p = '${root.path}/$name';
    await File(p).writeAsBytes(pzBuild(entries));
    return p;
  }

  Matcher refused(PreviewRefusal r) =>
      throwsA(isA<PreviewRefused>().having((e) => e.reason, 'reason', r));

  test('good zip lands in view/<32hex>', () async {
    final zip = await writeZip(
      'in.zip',
      withExtra(PzEntry('assets/a.otf', [5])),
    );
    final bundle = await unpackPreview(zipPath: zip, viewRoot: viewRoot.path);

    expect(
      bundle.dir,
      matches('^${RegExp.escape(viewRoot.path)}/[0-9a-f]{32}\$'),
    );
    expect(Directory(bundle.dir).existsSync(), isTrue);
    expect(viewRoot.listSync().length, 1);
    expect(viewRoot.listSync().first.path, bundle.dir);

    final expectedNames = {
      'index.html',
      'flutter_bootstrap.js',
      'flutter.js',
      'main.dart.js',
      'assets/a.otf',
    };
    expect(bundle.files.keys.toSet(), expectedNames);

    for (final path in bundle.files.values) {
      expect(path.startsWith('${bundle.dir}/'), isTrue);
      expect(File(path).existsSync(), isTrue);
    }
  });

  test('two opens give different folders', () async {
    final zip = await writeZip(
      'in.zip',
      withExtra(PzEntry('assets/a.otf', [5])),
    );
    final bundle1 = await unpackPreview(zipPath: zip, viewRoot: viewRoot.path);
    final bundle2 = await unpackPreview(zipPath: zip, viewRoot: viewRoot.path);
    expect(bundle1.dir, isNot(bundle2.dir));
  });

  test('refused zip leaves nothing', () async {
    final zip = await writeZip('bad.zip', [
      PzEntry('flutter_bootstrap.js', [1, 2, 3]),
      PzEntry('flutter.js', [1, 2, 3]),
      PzEntry('main.dart.js', [1, 2, 3]),
    ]);
    await expectLater(
      unpackPreview(zipPath: zip, viewRoot: viewRoot.path),
      refused(PreviewRefusal.missingRequired),
    );
    expect(viewRoot.listSync(), isEmpty);
  });

  test('bad name leaves nothing', () async {
    final zip = await writeZip(
      'badname.zip',
      withExtra(PzEntry('../x.js', [1])),
    );
    await expectLater(
      unpackPreview(zipPath: zip, viewRoot: viewRoot.path),
      refused(PreviewRefusal.badName),
    );
    expect(viewRoot.listSync(), isEmpty);
    expect(File('${root.path}/x.js').existsSync(), isFalse);
  });

  test('source over 25 MiB', () async {
    final overPath = '${root.path}/over.zip';
    await File(overPath)
        .writeAsBytes(List<int>.filled(25 * 1024 * 1024 + 1, 0));
    await expectLater(
      unpackPreview(zipPath: overPath, viewRoot: viewRoot.path),
      refused(PreviewRefusal.badSource),
    );
    expect(viewRoot.listSync(), isEmpty);

    final exactPath = '${root.path}/exact.zip';
    await File(exactPath).writeAsBytes(List<int>.filled(25 * 1024 * 1024, 0));
    await expectLater(
      unpackPreview(zipPath: exactPath, viewRoot: viewRoot.path),
      refused(PreviewRefusal.badZip),
    );
    expect(viewRoot.listSync(), isEmpty);
  });

  test('deletePreviewDir removes it', () async {
    final zip = await writeZip(
      'in.zip',
      withExtra(PzEntry('assets/a.otf', [5])),
    );
    final bundle = await unpackPreview(zipPath: zip, viewRoot: viewRoot.path);
    await deletePreviewDir(bundle.dir);
    expect(Directory(bundle.dir).existsSync(), isFalse);
    // second call should not throw
    await deletePreviewDir(bundle.dir);
  });
}

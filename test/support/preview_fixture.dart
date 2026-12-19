import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:sis/features/admin_panels/data/preview_unpacker.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import 'preview_zip.dart';

const previewPlaceholder = '/__sis_preview__/';

const previewFixtureExtras = <String>[
  'assets/f.otf',
  'a.json',
  'b.png',
  'c.webp',
  'd.wasm',
  'e.bin',
  'g.frag',
  'h.ttf',
  'i.woff2',
];

List<PzEntry> previewFixtureEntries({
  String? indexHtml,
  bool withExtras = true,
}) {
  final indexData = utf8.encode(
    indexHtml ??
        '<html><head><base href="$previewPlaceholder"></head><body>idx</body></html>',
  );
  final entries = <PzEntry>[
    PzEntry('index.html', indexData),
    PzEntry('flutter_bootstrap.js', utf8.encode('boot')),
    PzEntry('flutter.js', utf8.encode('flut')),
    PzEntry('main.dart.js', utf8.encode('var p="$previewPlaceholder";')),
  ];

  if (withExtras) {
    for (final name in previewFixtureExtras) {
      entries.add(PzEntry(name, utf8.encode('x:$name')));
    }
  }

  return entries;
}

Future<PreviewBundle> makePreviewBundle(
  Directory root, {
  String? indexHtml,
  bool withExtras = true,
}) async {
  final viewDir = Directory('${root.path}/view');
  if (!await viewDir.exists()) {
    await viewDir.create(recursive: true);
  }

  final zipPath = '${root.path}/in.zip';
  final zipData = pzBuild(
    previewFixtureEntries(indexHtml: indexHtml, withExtras: withExtras),
  );
  await File(zipPath).writeAsBytes(zipData);

  return await unpackPreview(zipPath: zipPath, viewRoot: viewDir.path);
}

Future<PreviewBundle?> makeSpikeBundle(Directory root) async {
  final dirPath =
      Platform.environment['SPIKE_WEB_DIR'] ?? '.dart_tool/spike_web';
  final dir = Directory(dirPath);
  if (!await dir.exists()) {
    return null;
  }

  final files = dir.listSync(recursive: true).whereType<File>().toList();

  final entries = <PzEntry>[];
  for (final file in files) {
    final relativePath = file.path
        .substring(dir.path.length + 1)
        .replaceAll('\\', '/');
    final data = await file.readAsBytes();
    entries.add(PzEntry(relativePath, data, method: 8));
  }

  final zipPath = '${root.path}/spike.zip';
  final zipData = pzBuild(entries);
  await File(zipPath).writeAsBytes(zipData);

  final viewDir = Directory('${root.path}/spike_view');
  if (!await viewDir.exists()) {
    await viewDir.create(recursive: true);
  }

  return await unpackPreview(zipPath: zipPath, viewRoot: viewDir.path);
}

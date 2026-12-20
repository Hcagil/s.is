import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../domain/mock_manifest.dart';
import '../domain/preview_bundle_rules.dart';
import 'preview_unpacker.dart';

/// Applies a delta zip on top of the full zip the phone holds and writes the
/// merged full set as a NEW zip at [outZip]. Throws [PreviewRefused] and leaves
/// nothing behind (no [outZip], no work folder) on ANY failure. Runs off the
/// UI isolate.
Future<void> mergeMockDelta({
  required String currentZip,
  required String deltaZip,
  required String base,
  required String outZip,
  required String workRoot,
}) =>
    Isolate.run(() => _mergeSync(currentZip, deltaZip, base, outZip, workRoot));

void _mergeSync(
  String currentZip,
  String deltaZip,
  String base,
  String outZip,
  String workRoot,
) {
  final random = Random.secure();
  final id = List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final work = p.join(workRoot, '$id.mrg');
  Directory(work).createSync(recursive: true);
  var ok = false;
  try {
    final cur = unpackPreviewSync(
      File(currentZip).readAsBytesSync(),
      p.join(work, 'cur'),
    );
    final currentInfos = <MockFileInfo>[];
    for (final entry in cur.entries) {
      final bytes = File(entry.value).readAsBytesSync();
      currentInfos.add(
        MockFileInfo(entry.key, mockSha256Hex(bytes), bytes.length),
      );
    }
    if (mockSha256Hex(mockManifestBytes(currentInfos)) != base) {
      throw const PreviewRefused(PreviewRefusal.needsFullPush);
    }

    final dlt = unpackPreviewSync(
      File(deltaZip).readAsBytesSync(),
      p.join(work, 'dlt'),
      required: {mockDeltaManifestName},
    );
    final manifestBytes = File(dlt[mockDeltaManifestName]!).readAsBytesSync();
    final entries = parseMockManifest(manifestBytes);
    if (entries == null) throw const PreviewRefused(PreviewRefusal.badZip);
    for (final name in dlt.keys) {
      if (name != mockDeltaManifestName &&
          !entries.any((e) => e.name == name)) {
        throw const PreviewRefused(PreviewRefusal.badZip);
      }
    }

    final merged = <String, Uint8List>{};
    var total = 0;
    for (final e in entries) {
      final path = dlt[e.name] ?? cur[e.name];
      if (path == null) throw const PreviewRefused(PreviewRefusal.badZip);
      final bytes = File(path).readAsBytesSync();
      if (bytes.length != e.size || mockSha256Hex(bytes) != e.sha256) {
        throw const PreviewRefused(PreviewRefusal.badZip);
      }
      total += bytes.length;
      merged[e.name] = bytes;
    }

    if (merged.length > previewMaxFiles) {
      throw const PreviewRefused(PreviewRefusal.tooMany);
    }
    if (total > previewMaxTotalBytes) {
      throw const PreviewRefused(PreviewRefusal.tooBig);
    }
    if (!merged.keys.toSet().containsAll(previewRequiredFiles)) {
      throw const PreviewRefused(PreviewRefusal.missingRequired);
    }
    if (!String.fromCharCodes(merged['index.html']!)
        .contains('/__sis_preview__/')) {
      throw const PreviewRefused(PreviewRefusal.missingBase);
    }
    final mergedInfos = [
      for (final e in entries)
        MockFileInfo(
          e.name,
          mockSha256Hex(merged[e.name]!),
          merged[e.name]!.length,
        ),
    ];
    if (mockSha256Hex(mockManifestBytes(mergedInfos)) !=
        mockSha256Hex(manifestBytes)) {
      throw const PreviewRefused(PreviewRefusal.badZip);
    }

    final archive = Archive();
    for (final entry in merged.entries) {
      archive.add(ArchiveFile.bytes(entry.key, entry.value));
    }
    final zipBytes = ZipEncoder().encode(archive);
    try {
      File(outZip).writeAsBytesSync(zipBytes);
    } on FileSystemException {
      throw const PreviewRefused(PreviewRefusal.writeFailed);
    }
    // Our own output must pass every unpack rule.
    unpackPreviewSync(Uint8List.fromList(zipBytes), p.join(work, 'chk'));
    ok = true;
  } on PreviewRefused {
    rethrow;
  } catch (_) {
    throw const PreviewRefused(PreviewRefusal.badZip);
  } finally {
    try {
      Directory(work).deleteSync(recursive: true);
      if (!ok && File(outZip).existsSync()) File(outZip).deleteSync();
    } on FileSystemException {
      // Nothing more can be cleaned here; the start-up sweep removes the rest.
    }
  }
}

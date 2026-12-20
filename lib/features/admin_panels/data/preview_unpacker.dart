import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../domain/preview_bundle_rules.dart';

/// Collects inflated chunks and refuses (tooBig) once more than [cap] bytes
/// came out.
final class _CapSink implements Sink<List<int>> {
  _CapSink(this.cap);

  final int cap;
  final BytesBuilder out = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (out.length + data.length > cap) {
      throw const PreviewRefused(PreviewRefusal.tooBig);
    }
    out.add(data);
  }

  @override
  void close() {}
}

/// Inflates raw deflate bytes [raw] (no zlib header) into at most [cap] bytes.
/// Throws [PreviewRefused] with [PreviewRefusal.tooBig] if the result exceeds
/// [cap], or [PreviewRefusal.badZip] if the data is not valid deflate.
Uint8List inflateCapped(Uint8List raw, int cap) {
  final sink = _CapSink(cap);
  try {
    final input = ZLibCodec(raw: true).decoder.startChunkedConversion(sink);
    for (var i = 0; i < raw.length; i += 1024) {
      input.add(Uint8List.sublistView(raw, i, min(i + 1024, raw.length)));
    }
    input.close();
  } on PreviewRefused {
    rethrow;
  } catch (_) {
    throw const PreviewRefused(PreviewRefusal.badZip);
  }
  return sink.out.takeBytes();
}

/// Validates every entry of the zip [zip] and writes the files under [staging]
/// (an existing empty folder). All or nothing: throws PreviewRefused for the
/// first bad entry (the caller deletes [staging]). Returns bundle name ->
/// absolute path.
Map<String, String> unpackPreviewSync(
  Uint8List zip,
  String staging, {
  Set<String> required = previewRequiredFiles,
}) {
  final names = <String>{};
  final lower = <String>{};
  final files = <String, String>{};
  var total = 0;

  try {
    final dir = ZipDirectory()..read(InputMemoryStream(zip));
    if (dir.fileHeaders.isEmpty) {
      throw const PreviewRefused(PreviewRefusal.badZip);
    }
    for (final h in dir.fileHeaders) {
      final name = h.filename;
      if (name.endsWith('/')) continue;

      if ((h.generalPurposeBitFlag & 1) != 0) {
        throw const PreviewRefused(PreviewRefusal.encrypted);
      }
      if (h.compressionMethod != 0 && h.compressionMethod != 8) {
        throw const PreviewRefused(PreviewRefusal.method);
      }

      if ((h.versionMadeBy >> 8) == 3) {
        final type = (h.externalFileAttributes >> 16) & 0xF000;
        if (type != 0 && type != 0x8000) {
          throw const PreviewRefused(PreviewRefusal.notRegular);
        }
      }

      if (!previewNameOk(name)) {
        throw PreviewRefused(
          previewMimeFor(name) == null
              ? PreviewRefusal.badExtension
              : PreviewRefusal.badName,
        );
      }

      if (!names.add(name) || !lower.add(name.toLowerCase())) {
        throw const PreviewRefused(PreviewRefusal.duplicate);
      }
      if (names.length > previewMaxFiles) {
        throw const PreviewRefused(PreviewRefusal.tooMany);
      }

      final zf = h.file;
      if (zf == null || zf.filename != name) {
        throw const PreviewRefused(PreviewRefusal.badZip);
      }

      final raw = zf.getStream(decompress: false).toUint8List();
      final Uint8List bytes;
      if (h.compressionMethod == 0) {
        if (raw.length > previewMaxFileBytes) {
          throw const PreviewRefused(PreviewRefusal.tooBig);
        }
        bytes = raw;
      } else {
        bytes = inflateCapped(raw, previewMaxFileBytes);
      }

      if (bytes.length != h.uncompressedSize || getCrc32(bytes) != h.crc32) {
        throw const PreviewRefused(PreviewRefusal.badZip);
      }

      total += bytes.length;
      if (total > previewMaxTotalBytes) {
        throw const PreviewRefused(PreviewRefusal.tooBig);
      }

      final target = p.join(staging, name);
      if (!p.isWithin(staging, target)) {
        throw const PreviewRefused(PreviewRefusal.badName);
      }

      try {
        File(target)
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes);
      } on FileSystemException {
        throw const PreviewRefused(PreviewRefusal.writeFailed);
      }

      files[name] = target;
    }

    if (!files.keys.toSet().containsAll(required)) {
      throw const PreviewRefused(PreviewRefusal.missingRequired);
    }

    return files;
  } on PreviewRefused {
    rethrow;
  } catch (_) {
    throw const PreviewRefused(PreviewRefusal.badZip);
  }
}

String _newViewId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Unpacks the decrypted zip at [zipPath] into a NEW folder
/// `<viewRoot>/<32 hex>`. Work runs off the UI isolate in `<hex>.part` and is
/// renamed when every check passed; on any failure the .part folder is deleted
/// and PreviewRefused is thrown. A zip over 25 MiB is refused (badSource).
Future<PreviewBundle> unpackPreview({
  required String zipPath,
  required String viewRoot,
}) async {
  final id = _newViewId();
  final staging = p.join(viewRoot, '$id.part');
  final finalDir = p.join(viewRoot, id);
  try {
    if (await File(zipPath).length() > 25 * 1024 * 1024) {
      throw const PreviewRefused(PreviewRefusal.badSource);
    }
    await Directory(staging).create(recursive: true);
    final names = await Isolate.run(
      () => unpackPreviewSync(
        File(zipPath).readAsBytesSync(),
        staging,
      ).keys.toList(),
    );
    await Directory(staging).rename(finalDir);
    return PreviewBundle(
      dir: finalDir,
      files: {for (final n in names) n: p.join(finalDir, n)},
    );
  } catch (e) {
    await deletePreviewDir(staging);
    if (e is FileSystemException) {
      throw const PreviewRefused(PreviewRefusal.writeFailed);
    }
    rethrow;
  }
}

/// Deletes [dir] with everything in it; a folder that is already gone is fine.
Future<void> deletePreviewDir(String dir) async {
  try {
    await Directory(dir).delete(recursive: true);
  } on PathNotFoundException {
    return;
  }
}

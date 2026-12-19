import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/mock_update.dart';
import 'mock_delta.dart';
import 'preview_unpacker.dart';

/// The real zip work of a mock update. Never throws; a failure is false or
/// null and logs only the error type.
final class PreviewMockUpdater implements MockUpdater {
  PreviewMockUpdater({Future<Directory> Function()? root})
    : _root = root ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _root;

  @override
  Future<bool> checkFull(String zipPath) async {
    try {
      final root = (await _root()).path;
      final bundle = await unpackPreview(
        zipPath: zipPath,
        viewRoot: p.join(root, 'admin_files', 'view'),
      );
      await deletePreviewDir(bundle.dir);
      return true;
    } catch (e) {
      dev.log('mock check failed: ${e.runtimeType}', name: 'sis.preview');
      return false;
    }
  }

  @override
  Future<String?> mergeDelta({
    required String currentZip,
    required String deltaZip,
    required String base,
  }) async {
    try {
      final root = (await _root()).path;
      final random = Random.secure();
      final id = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final out = p.join(root, 'admin_files', 'in', '$id.zip');
      await Directory(p.dirname(out)).create(recursive: true);
      await mergeMockDelta(
        currentZip: currentZip,
        deltaZip: deltaZip,
        base: base,
        outZip: out,
        workRoot: p.join(root, 'admin_files', 'mrg'),
      );
      return out;
    } catch (e) {
      dev.log('mock merge failed: ${e.runtimeType}', name: 'sis.preview');
      return null;
    }
  }
}

import 'dart:async';

import 'package:flutter/material.dart';

import '../core/failure.dart';
import '../features/admin_panels/domain/admin_file.dart';
import '../features/admin_panels/domain/admin_file_actions.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/domain/preview_viewer.dart';
import '../features/chat/domain/file_attachment.dart';
import '../features/chat/domain/file_repository.dart';

/// Navigator key used to show preview-only dialogs.
final GlobalKey<NavigatorState> previewNavKey = GlobalKey<NavigatorState>();

/// Returns the file name part of [path].
String _name(String path) => path.split('/').last;

/// Shows a plain preview dialog with [title] and [body].
void _say(String title, String body) {
  unawaited(
    showDialog<void>(
      context: previewNavKey.currentContext!,
      builder: (_) => AlertDialog(title: Text(title), content: Text(body)),
    ),
  );
}

/// Preview-only fake of [AdminFileActions].
class PreviewActions implements AdminFileActions {
  /// Creates a preview actions fake.
  const PreviewActions();

  @override
  Future<String?> readText(String path) async {
    final name = _name(path);
    if (name == 'broken.txt') return null;
    if (name.endsWith('.md')) {
      return '# Release notes\n\nThis is **bold** text.\n\n- first point\n- second point\n\n## Next\n\nMore text.\n';
    }
    return List.generate(
      60,
      (i) => 'Line ${i + 1} of the sample text file.',
    ).join('\n');
  }

  @override
  Future<bool> share(String path) async {
    _say(
      'Android share screen',
      'The phone\'s own share screen opens here with ${_name(path)}. (A system screen.)',
    );
    return true;
  }

  @override
  Future<bool> saveToDownloads(String path, String name) async {
    if (name == 'save-fails.txt') return false;
    return true;
  }
}

/// Preview-only fake of [DeviceFiles].
class PreviewDeviceFiles implements DeviceFiles {
  /// Creates a preview device files fake.
  const PreviewDeviceFiles();

  @override
  Future<FilePick> pick() async => const FilePick();

  @override
  Future<String?> storedPath(String messageId, String name) async => null;

  @override
  Future<String> pathFor(String messageId, String name) async =>
      '/preview/$name';

  @override
  Future<bool> open(String path) async {
    if (path.endsWith('.bin')) return false;
    _say('Phone app', 'The file opens in a phone app: ${_name(path)}');
    return true;
  }

  @override
  Future<void> clear() async {}
}

/// Preview-only fake of [AdminFileTransfer].
class PreviewTransfer implements AdminFileTransfer {
  /// Creates a preview transfer fake.
  PreviewTransfer();

  final Map<String, int> _calls = {};

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    return const Err(NetworkFailure('not in preview'));
  }

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    final n = _calls[p.name] = (_calls[p.name] ?? 0) + 1;
    for (var i = 1; i <= 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      onProgress?.call(i / 4);
    }
    if (p.name.startsWith('never-') ||
        (p.name.startsWith('later-') && n == 1)) {
      return const Err(NetworkFailure('Download failed'));
    }
    return Ok('/preview/${p.name}');
  }

  @override
  Future<void> deleteObject(String path) async {}

  @override
  Future<void> deleteFile(String path) async {}

  @override
  Future<void> wipe() async {}
}

/// Preview-only fake of [PreviewHandle] that never fails.
class _PreviewHandle implements PreviewHandle {
  final Future<void> _failed = Completer<void>().future;

  @override
  Uri get entryUri => Uri.parse('about:blank');

  @override
  Future<void> get failed => _failed;

  @override
  Future<void> close() async {}
}

/// Preview-only replacement for the zip viewer opener.
Future<PreviewHandle> previewOpener(String zipPath) async => _PreviewHandle();

/// Preview-only placeholder widget shown in place of the viewer.
Widget previewMockView(Uri entryUri) =>
    const Center(child: Text('The mock screen shows here.'));

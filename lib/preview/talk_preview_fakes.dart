import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/failure.dart';
import '../features/admin_panels/application/admin_files_controller.dart';
import '../features/admin_panels/domain/admin_file_actions.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/domain/admin_file_rules.dart';
import '../features/chat/domain/file_attachment.dart';
import '../features/chat/domain/file_repository.dart';

/// Fake [DeviceFiles] for the web preview: every pick gives one small file and one too big.
class PreviewDeviceFiles implements DeviceFiles {
  @override
  Future<FilePick> pick() async => const FilePick(
    files: [
      PickedFile(
        id: 'p1',
        path: '/preview/new.pdf',
        name: 'new.pdf',
        mime: 'application/pdf',
        size: 30000,
      ),
    ],
    tooBig: 1,
  );

  @override
  Future<String?> storedPath(String messageId, String name) async => null;

  @override
  Future<String> pathFor(String messageId, String name) async =>
      '/preview/$name';

  @override
  Future<bool> open(String path) async => true;

  @override
  Future<void> clear() async {}
}

/// Fake [AdminFileActions] for the web preview.
class PreviewFileActions implements AdminFileActions {
  @override
  Future<String?> readText(String path) async =>
      '# Notes\n\nA short note shown in our own viewer.\n';

  @override
  Future<bool> share(String path) async => true;

  @override
  Future<bool> saveToDownloads(String path, String name) async => true;
}

/// Draws a small gradient picture for the preview.
Future<Uint8List> previewPhotoBytes() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 480, 320),
    ui.Paint()
      ..shader = ui.Gradient.linear(
        const ui.Offset(0, 0),
        const ui.Offset(480, 320),
        [const Color(0xFF3B82F6), const Color(0xFFF59E0B)],
      ),
  );
  final img = await recorder.endRecording().toImage(480, 320);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Fake file controller: a send or a retry shows the sending card for 2 s, then sent.
class PreviewFiles extends AdminFilesController {
  PreviewFiles(this._start);

  final List<AdminFileEntry> _start;

  @override
  List<AdminFileEntry> build() => _start;

  void _setState(String id, AdminFileState s) {
    state = [for (final e in state) e.id == id ? e.copyWith(state: s) : e];
  }

  Future<void> _fakeSend(String id) async {
    _setState(id, AdminFileState.sending);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (ref.mounted) _setState(id, AdminFileState.sent);
  }

  @override
  Future<Failure?> send({
    required String path,
    required String name,
    required String mime,
    required int size,
    String? conv,
  }) async {
    final id = 'u${DateTime.now().microsecondsSinceEpoch}';
    state = [
      ...state,
      AdminFileEntry(
        id: id,
        dir: AdminFileDir.up,
        name: name,
        size: size,
        state: AdminFileState.sending,
        at: DateTime.now().millisecondsSinceEpoch,
        conv: conv,
      ),
    ];
    await _fakeSend(id);
    return null;
  }

  @override
  Future<Failure?> retry(String id) async {
    await _fakeSend(id);
    return null;
  }

  @override
  Future<String?> localPathFor(String id) async =>
      state.where((x) => x.id == id).firstOrNull?.localPath;
}

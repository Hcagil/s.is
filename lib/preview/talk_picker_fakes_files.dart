import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/failure.dart';
import '../features/admin_panels/application/admin_files_controller.dart';
import '../features/admin_panels/domain/admin_file.dart';
import '../features/admin_panels/domain/admin_file_entry.dart';
import '../features/admin_panels/domain/admin_file_rules.dart';
import '../features/chat/domain/attachment.dart';
import '../features/chat/domain/file_attachment.dart';
import '../features/chat/domain/file_repository.dart';
import '../features/chat/domain/gallery.dart';
import '../features/chat/domain/video.dart';
import '../features/chat/domain/png_size.dart';
import '../features/admin_panels/presentation/admin_file_bubble.dart'
    show previewPhotos;
import '../features/chat/domain/video_gallery.dart';

class PreviewFiles extends AdminFilesController {
  @override
  Future<Failure?> sendImage(
    PickedImage image, {
    required String tag,
    String? conv,
    String? caption,
    void Function()? onCopied,
  }) {
    onCopied?.call();
    final path = 'preview/${previewPhotos.length}.jpg';
    previewPhotos[path] = image.bytes;
    final shape = pngDimensions(image.bytes);
    return send(
      w: shape?.width,
      h: shape?.height,
      path: path,
      name: 'IMG_$tag.jpg',
      mime: image.contentType,
      size: image.bytes.length,
      conv: conv,
      caption: caption,
    );
  }
}

class FakeAdminTransfer implements AdminFileTransfer {
  int _uploads = 0;

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    for (final f in [0.33, 0.66, 1.0]) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      onProgress?.call(f);
    }
    if (++_uploads == 2) return const Err(NetworkFailure('preview'));
    return Ok(
      AdminFilePointer(
        dir: AdminFileDir.up,
        path: 'x/y',
        key: '',
        size: 1,
        csize: 1,
        digest: '',
        name: name,
        mime: mime,
        exp: 0,
      ),
    );
  }

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    return const Err(NotAllowedFailure());
  }

  @override
  Future<void> deleteObject(String path) async {}

  @override
  Future<void> deleteFile(String path) async {}

  @override
  Future<Result<String>> keepSent(String srcPath) async {
    return const Err(NotAllowedFailure());
  }

  @override
  Future<void> wipe() async {}
}

class FakeDeviceFiles implements DeviceFiles {
  @override
  Future<FilePick> pick() async {
    return const FilePick(
      files: [
        PickedFile(
          id: 'f1',
          path: 'preview/report.pdf',
          name: 'report.pdf',
          mime: 'application/pdf',
          size: 120000,
        ),
      ],
    );
  }

  @override
  Future<String?> storedPath(String messageId, String name) async {
    return null;
  }

  @override
  Future<String> pathFor(String messageId, String name) async {
    return 'preview/$messageId/$name';
  }

  @override
  Future<bool> open(String path) async {
    return false;
  }

  @override
  Future<void> clear() async {}
}

class FakeVideoGallery implements VideoGallery {
  @override
  Future<GalleryAccess> requestAccess() async => GalleryAccess.full;

  @override
  Future<List<GalleryVideo>> recent({int page = 0, int count = 60}) async {
    if (page == 0) {
      return const [
        GalleryVideo(id: 'v0', durationMs: 42000),
        GalleryVideo(id: 'v1', durationMs: 95000),
        GalleryVideo(id: 'big', durationMs: 120000),
        GalleryVideo(id: 'long', durationMs: 400000),
      ];
    }
    return const [];
  }

  @override
  Future<Uint8List?> thumbnail(GalleryVideo video, {int size = 240}) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final paint = ui.Paint()
      ..color = HSLColor.fromAHSL(
        1,
        (video.id.hashCode % 360).toDouble(),
        .5,
        .4,
      ).toColor();
    canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 96, 96), paint);
    final image = await recorder.endRecording().toImage(96, 96);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  @override
  Future<void> selectMore() async {}

  @override
  Future<void> openSettings() async {}

  @override
  Future<VideoPick> prepare(List<GalleryVideo> chosen) async {
    return VideoPick(
      videos: [
        for (final v in chosen)
          if (v.durationMs <= 300000)
            VideoSource(
              id: v.id,
              path: 'preview/${v.id}.mp4',
              name: '${v.id}.mp4',
              size: v.id == 'big' ? 40000000 : 3000000,
              durationMs: v.durationMs,
              width: 720,
              height: 1280,
              thumbPath: '',
            ),
      ],
      tooLong: chosen.where((v) => v.durationMs > 300000).length,
    );
  }
}

class FakeDeviceVideos implements DeviceVideos {
  @override
  Future<VideoPick> pick() async {
    return const VideoPick();
  }

  @override
  Future<Result<PickedFile>> compress(
    VideoSource source, {
    void Function(double fraction)? onProgress,
  }) async {
    for (var i = 1; i <= 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      onProgress?.call(i / 10);
    }
    if (source.id == 'big') {
      return const Err(VideoTooBigFailure());
    }
    return Ok(
      PickedFile(
        id: source.id,
        path: source.path,
        name: source.name,
        mime: 'video/mp4',
        size: 3000000,
        durationMs: source.durationMs,
      ),
    );
  }

  @override
  Future<void> cancelCompression() async {}

  @override
  Future<void> discard(VideoSource source) async {}
}

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../features/chat/domain/attachment.dart';
import '../features/chat/domain/external_picker.dart';
import '../features/chat/domain/gallery.dart';

Future<Uint8List> swatchPng(int n, int size) async {
  final colour = HSLColor.fromAHSL(
    1,
    ((n * 37) % 360).toDouble(),
    .6,
    .5,
  ).toColor();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..color = colour;
  // Square, tall or wide by number, with the number drawn on it.
  final width = n % 3 == 1 ? size * 9 ~/ 16 : size;
  final height = n % 3 == 2 ? size * 9 ~/ 16 : size;
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    paint,
  );
  final label = TextPainter(
    text: TextSpan(
      text: '$n',
      style: TextStyle(
        color: const ui.Color(0xFFFFFFFF),
        fontSize: size / 4,
        fontWeight: FontWeight.w800,
      ),
    ),
    textDirection: ui.TextDirection.ltr,
  )..layout();
  label.paint(
    canvas,
    ui.Offset((width - label.width) / 2, (height - label.height) / 2),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

int photoNumber(String id) => int.tryParse(id.substring(1)) ?? 0;

class FakeGallery implements Gallery {
  @override
  Future<GalleryAccess> requestAccess() async {
    return GalleryAccess.full;
  }

  @override
  Future<List<GalleryPhoto>> recent({int page = 0, int count = 60}) async {
    if (page == 0) {
      return List.generate(24, (i) => GalleryPhoto('p$i'));
    }
    return const [];
  }

  @override
  Future<Uint8List?> thumbnail(GalleryPhoto photo, {int size = 240}) async {
    return swatchPng(photoNumber(photo.id), 96);
  }

  @override
  Future<PickedImage?> load(GalleryPhoto photo) async {
    if (photo.id == 'p5') {
      return null;
    }
    return PickedImage(
      bytes: await swatchPng(photoNumber(photo.id), 400),
      contentType: 'image/jpeg',
      extension: 'jpg',
    );
  }

  @override
  Future<PickedImage?> loadForCrop(GalleryPhoto photo) async {
    return load(photo);
  }

  @override
  Future<void> selectMore() async {}

  @override
  Future<void> openSettings() async {}
}

class FakeExternalPicker implements ExternalPicker {
  int _shots = 0;

  @override
  Future<ExternalPickResult> pickAttachments() async {
    return ExternalPickedImages([
      for (var i = 0; i < 10; i++)
        PickedImage(
          bytes: await swatchPng(40 + i, 400),
          contentType: 'image/jpeg',
          extension: 'jpg',
        ),
    ], dropped: 2);
  }

  @override
  Future<ExternalPickResult> takePhoto() async {
    if (_shots++ == 0) return const ExternalPickFailed();
    return ExternalPickedImages([
      PickedImage(
        bytes: await swatchPng(50, 400),
        contentType: 'image/jpeg',
        extension: 'jpg',
      ),
    ]);
  }

  @override
  Future<ExternalPickResult> pickProfilePicture() async {
    return const ExternalPickCancelled();
  }
}

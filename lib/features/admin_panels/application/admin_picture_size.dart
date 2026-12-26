import 'dart:io';
import 'dart:ui' as ui;

/// The width and height a picture is shown with, read from its header only
/// (nothing is decoded); null when there is no readable header.
Future<({int w, int h})?> adminPictureSize(String path) async {
  try {
    if (!File(path).existsSync()) return null;
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    try {
      final head = await ui.ImageDescriptor.encoded(buffer);
      final size = (w: head.width, h: head.height);
      head.dispose();
      return size;
    } finally {
      buffer.dispose();
    }
  } catch (_) {
    return null;
  }
}

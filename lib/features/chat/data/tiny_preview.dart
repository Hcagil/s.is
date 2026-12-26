import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:imcodec/imcodec.dart' as img;

/// A tiny PNG of [bytes] (an encoded image), [width] pixels wide, for the
/// blurred preview a receiver sees before the photo arrives. Null when the
/// image cannot be decoded or no preview fits in 2900 bytes: the database
/// refuses a preview over 4000 base64 characters (about 2997 bytes), and a
/// busy photo at 24 pixels can exceed that, which would fail the whole send.
/// A missing preview only means the receiver waits.
Future<Uint8List?> tinyPreview(Uint8List bytes, {int width = 24}) async {
  for (final w in [width, 16, 12, 8]) {
    final png = await _png(bytes, w);
    if (png != null && png.length <= 2900) return png;
  }
  return null;
}

Future<Uint8List?> _png(Uint8List bytes, int width) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    return data?.buffer.asUint8List();
  } catch (e) {
    return null;
  }
}

/// The largest preview a locked photo carries. A push has room for about 1400 bytes of a locked message beside the picture's link; base64 of this leaves some for a caption.
const lockedPreviewBytes = 540;

/// The preview [preview] (a tiny PNG, see [tinyPreview]) as a WebP of the same shape, about a fifth of the bytes: behind the blur they look the same. Null when it cannot be decoded or made small enough.
Future<Uint8List?> lockedPreview(Uint8List preview) async {
  if (preview.length <= lockedPreviewBytes) return preview;
  try {
    final source = await ui.instantiateImageCodec(preview);
    final first = await source.getNextFrame();
    final width = first.image.width;
    first.image.dispose();
    source.dispose();
    for (final w in [width, 16, 8]) {
      final codec = await ui.instantiateImageCodec(
        preview,
        targetWidth: w < width ? w : width,
      );
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      final image = img.Image.fromBytes(
        width: frame.image.width,
        height: frame.image.height,
        bytes: data!.buffer,
        bytesOffset: data.offsetInBytes,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      );
      frame.image.dispose();
      codec.dispose();
      for (final q in [50, 30, 10]) {
        final out = img.encodeWebP(
          image,
          options: img.WebPEncodeOptions(quality: q),
        );
        if (out.length <= lockedPreviewBytes) return out;
      }
    }
  } catch (_) {
    // Not a picture: the receiver waits for the photo without a preview.
  }
  return null;
}

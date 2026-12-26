import 'dart:typed_data';

/// Width and height from a PNG header (the IHDR chunk is always first: width
/// at bytes 16-19, height at 20-23, big-endian). Null for anything that is
/// not a PNG with a non-zero size.
({int width, int height})? pngDimensions(Uint8List? png) {
  if (png == null || png.length < 24) return null;
  if (png[0] != 0x89 || png[1] != 0x50 || png[2] != 0x4E || png[3] != 0x47) {
    return null;
  }
  final data = ByteData.sublistView(png);
  final width = data.getUint32(16);
  final height = data.getUint32(20);
  if (width == 0 || height == 0) return null;
  return (width: width, height: height);
}

/// Width and height of a WebP picture, from the first chunk after its RIFF header. Null for anything else.
({int width, int height})? webpDimensions(Uint8List? webp) {
  if (webp == null || webp.length < 30) return null;
  String tag(int at) => String.fromCharCodes(webp, at, at + 4);
  if (tag(0) != 'RIFF' || tag(8) != 'WEBP') return null;
  final data = ByteData.sublistView(webp);
  final (int width, int height) = switch (tag(12)) {
    // Lossy: after the frame tag and the start code, 14 bits each.
    'VP8 ' => (
      data.getUint16(26, Endian.little) & 0x3fff,
      data.getUint16(28, Endian.little) & 0x3fff,
    ),
    // With transparency: the canvas, 24 bits each, less one.
    'VP8X' => (
      (data.getUint32(24, Endian.little) & 0xffffff) + 1,
      (data.getUint32(26, Endian.little) >> 8) + 1,
    ),
    _ => (0, 0),
  };
  return width == 0 || height == 0 ? null : (width: width, height: height);
}

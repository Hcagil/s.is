import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A minimal ZIP writer used only in tests.
///
/// The API is intentionally tiny: it accepts a list of [PzEntry]s and
/// returns the ZIP archive as a [Uint8List].
///
/// The implementation follows the ZIP specification closely enough for
/// the tests that use it.  No external packages are imported; only
/// `dart:typed_data`, `dart:io` and `dart:convert` are used.

/// Represents a single entry in the ZIP archive.
///
/// * [name] – the entry name as a UTF‑8 string.
/// * [data] – the raw bytes of the entry.
/// * [method] – compression method (0 = stored, 8 = deflate, others are
///   written verbatim).
/// * [flags] – general‑purpose flags written to the headers.
/// * [externalAttrs] – external file attributes written to the central
///   directory header.
/// * [claimedUncompressed] – size to advertise in the headers; if null,
///   the actual data length is used.
/// * [rawName] – optional raw name bytes; if provided, they are used
///   instead of UTF‑8 encoding of [name].
class PzEntry {
  /// Creates a ZIP entry.
  const PzEntry(
    this.name,
    this.data, {
    this.method = 0,
    this.flags = 0,
    this.externalAttrs = 0,
    this.claimedUncompressed,
    this.rawName,
  });

  /// Entry name.
  final String name;

  /// Entry data.
  final List<int> data;

  /// Compression method.
  final int method;

  /// General‑purpose flags.
  final int flags;

  /// External file attributes.
  final int externalAttrs;

  /// Size to advertise in the headers.
  final int? claimedUncompressed;

  /// Raw name bytes (if non‑null).
  final List<int>? rawName;
}

/// Builds a ZIP archive from the given [entries].
///
/// Returns the archive as a [Uint8List].
Uint8List pzBuild(List<PzEntry> entries) {
  final builder = BytesBuilder();
  final offsets = <int>[];
  final central = BytesBuilder();

  // CRC32 table.
  const int _poly = 0xEDB88320;
  final table = List<int>.generate(256, (i) {
    var crc = i;
    for (var j = 0; j < 8; j++) {
      if ((crc & 1) != 0) {
        crc = (crc >> 1) ^ _poly;
      } else {
        crc >>= 1;
      }
    }
    return crc;
  });

  int crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (var b in data) {
      crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFF;
  }

  for (final e in entries) {
    final nameBytes = e.rawName ?? utf8.encode(e.name);
    final payload = e.method == 8
        ? ZLibCodec(raw: true).encode(e.data)
        : e.method == 0
        ? e.data
        : e.data; // other methods: payload unchanged
    final crc = crc32(e.data);
    final csize = payload.length;
    final usize = e.claimedUncompressed ?? e.data.length;
    final offset = builder.length;
    offsets.add(offset);

    // Local file header
    builder
      ..addUint32LE(0x04034b50) // signature
      ..addUint16LE(20) // version needed
      ..addUint16LE(e.flags)
      ..addUint16LE(e.method)
      ..addUint16LE(0) // mod time
      ..addUint16LE(0x21) // mod date
      ..addUint32LE(crc)
      ..addUint32LE(csize)
      ..addUint32LE(usize)
      ..addUint16LE(nameBytes.length)
      ..addUint16LE(0) // extra length
      ..add(nameBytes)
      ..add(payload);

    // Central directory header
    central
      ..addUint32LE(0x02014b50) // signature
      ..addUint16LE(0x031E) // made by (Unix)
      ..addUint16LE(20) // version needed
      ..addUint16LE(e.flags)
      ..addUint16LE(e.method)
      ..addUint16LE(0) // mod time
      ..addUint16LE(0x21) // mod date
      ..addUint32LE(crc)
      ..addUint32LE(csize)
      ..addUint32LE(usize)
      ..addUint16LE(nameBytes.length)
      ..addUint16LE(0) // extra length
      ..addUint16LE(0) // comment length
      ..addUint16LE(0) // disk number start
      ..addUint16LE(0) // internal attrs
      ..addUint32LE(e.externalAttrs)
      ..addUint32LE(offset)
      ..add(nameBytes);
  }

  final cdOffset = builder.length;
  builder.add(central.takeBytes());

  final cdSize = builder.length - cdOffset;
  // End of central directory
  builder
    ..addUint32LE(0x06054b50)
    ..addUint16LE(0) // disk number
    ..addUint16LE(0) // central dir disk number
    ..addUint16LE(entries.length) // total entries on this disk
    ..addUint16LE(entries.length) // total entries
    ..addUint32LE(cdSize)
    ..addUint32LE(cdOffset)
    ..addUint16LE(0); // comment length

  return builder.takeBytes();
}

// Extension helpers for BytesBuilder to write little‑endian values.
extension on BytesBuilder {
  void addUint16LE(int value) => add([value & 0xFF, (value >> 8) & 0xFF]);
  void addUint32LE(int value) => add([
    value & 0xFF,
    (value >> 8) & 0xFF,
    (value >> 16) & 0xFF,
    (value >> 24) & 0xFF,
  ]);
}

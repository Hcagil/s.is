import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'preview_bundle_rules.dart';

/// The zip entry that carries the new version's manifest in a delta zip.
const String mockDeltaManifestName = 'delta-manifest.json';

/// Longest delta manifest, in bytes.
const int mockManifestMaxBytes = 64 * 1024;

/// One file of a live mock's full set: its zip name, sha256 (64 lowercase hex) and size in bytes.
final class MockFileInfo {
  const MockFileInfo(this.name, this.sha256, this.size);
  final String name;
  final String sha256;
  final int size;
}

/// sha256 of [bytes] as 64 lowercase hex.
String mockSha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// The canonical manifest bytes of a full set: UTF-8 of the compact JSON
/// {"files":[{"name":..,"sha256":..,"size":..},...],"format":1}, files sorted
/// by name in plain string order, object keys in the order name, sha256, size,
/// no spaces, no trailing newline.
Uint8List mockManifestBytes(List<MockFileInfo> files) {
  final sorted = List<MockFileInfo>.of(files)
    ..sort((a, b) => a.name.compareTo(b.name));
  final manifest = <String, Object>{
    'files': [
      for (final f in sorted)
        <String, Object>{'name': f.name, 'sha256': f.sha256, 'size': f.size},
    ],
    'format': 1,
  };
  return Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
}

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Parses delta-manifest bytes strictly, or returns null. Never throws.
/// Rules: at most [mockManifestMaxBytes]; valid UTF-8 and JSON; exactly the
/// keys files and format (format 1); every file has exactly name, sha256, size;
/// names pass [previewNameOk], are not the manifest's own name, are unique
/// ignoring case and strictly ascending; sha256 is 64 lowercase hex; size is
/// 0..[previewMaxFileBytes]; and the bytes equal the canonical re-encoding.
List<MockFileInfo>? parseMockManifest(Uint8List bytes) {
  if (bytes.length > mockManifestMaxBytes) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, dynamic> ||
      decoded.length != 2 ||
      decoded['format'] != 1) {
    return null;
  }
  final filesValue = decoded['files'];
  if (filesValue is! List<dynamic>) return null;

  final parsed = <MockFileInfo>[];
  final seen = <String>{};
  String? previous;
  for (final item in filesValue) {
    if (item is! Map<String, dynamic> || item.length != 3) return null;
    final name = item['name'];
    final hash = item['sha256'];
    final size = item['size'];
    if (name is! String ||
        hash is! String ||
        size is! int ||
        !previewNameOk(name) ||
        name == mockDeltaManifestName ||
        !_hex64.hasMatch(hash) ||
        size < 0 ||
        size > previewMaxFileBytes ||
        !seen.add(name.toLowerCase()) ||
        (previous != null && name.compareTo(previous) <= 0)) {
      return null;
    }
    previous = name;
    parsed.add(MockFileInfo(name, hash, size));
  }
  final canonical = mockManifestBytes(parsed);
  if (canonical.length != bytes.length) return null;
  for (var i = 0; i < bytes.length; i++) {
    if (canonical[i] != bytes[i]) return null;
  }
  return parsed;
}

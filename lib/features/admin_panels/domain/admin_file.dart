import 'dart:convert';

import 'admin_file_rules.dart';

/// The pointer to an encrypted file, carried inside a sealed admin-view item (spec docs/ADMIN_VIEW_FILES.md section 1).
final class AdminFilePointer {
  const AdminFilePointer({
    required this.dir,
    required this.path,
    required this.key,
    required this.size,
    required this.csize,
    required this.digest,
    required this.name,
    required this.mime,
    required this.exp,
    this.conv,
    this.text,
    this.preview = false,
  });
  final AdminFileDir dir;

  /// `<uploader uid>/<32 lowercase hex>`
  final String path;

  /// Base64 (standard, padded) of 32 bytes.
  final String key;
  final int size;
  final int csize;

  /// 64 lowercase hex.
  final String digest;

  /// Already adminFileDisplayName'd.
  final String name;
  final String mime;

  /// Unix seconds.
  final int exp;
  final String? conv;
  final String? text;

  /// True when the sealed pointer carries "view":"preview" (a live mock the viewer may open).
  final bool preview;

  /// The 32 key bytes, or null when [key] is not valid base64 of exactly 32 bytes. Never throws.
  List<int>? get keyBytes => _tryBase64Decode32(key);

  /// True when [j] says kind 'file' with an integer v other than 1 (a newer app is needed). Never throws.
  static bool isNewerVersion(Map<String, Object?> j) =>
      j['kind'] == 'file' && j['v'] is int && j['v'] != 1;

  /// The pointer in [j] for direction [dir], or null when ANY rule fails (drop the item). Never throws. Unknown extra fields are ignored.
  static AdminFilePointer? tryParse(Map<String, Object?> j, AdminFileDir dir) {
    if (j['kind'] != 'file' || j['v'] != 1 || j['dir'] != dir.wire) {
      return null;
    }

    final path = j['path'];
    if (path is! String) return null;
    final slashIndex = path.indexOf('/');
    if (slashIndex < 0) return null;
    if (!adminFileUuidOk(path.substring(0, slashIndex))) return null;
    if (!adminFilePathOk(path, path.substring(0, slashIndex))) return null;

    final key = j['key'];
    if (key is! String || _tryBase64Decode32(key) == null) return null;

    final size = j['size'];
    if (size is! int || size < 0 || size > adminFileMaxBytes) return null;

    final csize = j['csize'];
    if (csize is! int || csize != adminFileCsize(size)) return null;

    final digest = j['digest'];
    if (digest is! String || !_isHex(digest, 64)) return null;

    final rawName = j['name'];
    if (rawName is! String) return null;
    final nameBytes = utf8.encode(rawName).length;
    if (nameBytes < 1 || nameBytes > 255) return null;
    final displayName = adminFileDisplayName(rawName);

    final mime = j['mime'];
    if (mime is! String || mime.length > 255) return null;

    final exp = j['exp'];
    if (exp is! int) return null;

    final conv = j['conv'];
    final text = j['text'];
    return AdminFilePointer(
      dir: dir,
      path: path,
      key: key,
      size: size,
      csize: csize,
      digest: digest,
      name: displayName.isEmpty ? 'file' : displayName,
      mime: mime.isEmpty ? 'application/octet-stream' : mime,
      exp: exp,
      conv: conv is String && conv.isNotEmpty ? conv : null,
      text: text is String
          ? (text.length > 4000 ? text.substring(0, 4000) : text)
          : null,
      preview: j['view'] == 'preview',
    );
  }

  /// The JSON map to send: kind 'file', v 1, dir (wire), path, key, size, csize, digest, name, mime, exp, plus conv and text only when not null.
  Map<String, Object?> toJson() => {
    'kind': 'file',
    'v': 1,
    'dir': dir.wire,
    'path': path,
    'key': key,
    'size': size,
    'csize': csize,
    'digest': digest,
    'name': name,
    'mime': mime,
    'exp': exp,
    'conv': ?conv,
    'text': ?text,
    if (preview) 'view': 'preview',
  };
}

bool _isHex(String s, int length) {
  if (s.length != length) return false;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (!((c >= 48 && c <= 57) || (c >= 97 && c <= 102))) return false;
  }
  return true;
}

List<int>? _tryBase64Decode32(String key) {
  if (key.length != 44) return null;
  try {
    final bytes = base64Decode(key);
    return bytes.length == 32 ? bytes : null;
  } on FormatException {
    return null;
  }
}

import 'dart:convert';

import 'admin_file_rules.dart';
import 'admin_mock_about.dart';

/// Optional media fields the computer adds to a pointer; old pointers have none.
final class AdminFileMeta {
  const AdminFileMeta({
    this.media,
    this.w,
    this.h,
    this.durationMs,
    this.caption,
    this.fileId,
    this.about,
  });

  final String? media;
  final int? w;
  final int? h;
  final int? durationMs;
  final String? caption;
  final String? fileId;

  /// Phone-sent only: the mock the file is about.
  final AdminMockAbout? about;

  /// True when all seven fields are null.
  bool get isEmpty =>
      media == null &&
      w == null &&
      h == null &&
      durationMs == null &&
      caption == null &&
      fileId == null &&
      about == null;

  /// Parses [j] leniently. Never throws; a wrong-typed or out-of-range value becomes null.
  static AdminFileMeta fromJson(Map<String, Object?> j) {
    final media = j['media'];
    final w = j['w'];
    final h = j['h'];
    final durationMs = j['durationMs'];
    final caption = j['caption'];
    final fileId = j['fileId'];
    return AdminFileMeta(
      media:
          media is String &&
              const {'image', 'video', 'audio', 'file'}.contains(media)
          ? media
          : null,
      w: w is int && w >= 1 && w <= 65535 ? w : null,
      h: h is int && h >= 1 && h <= 65535 ? h : null,
      durationMs: durationMs is int && durationMs >= 0 && durationMs <= 86400000
          ? durationMs
          : null,
      caption:
          caption is String &&
              caption.isNotEmpty &&
              caption.length <= adminCaptionMax
          ? caption
          : null,
      fileId: fileId is String && RegExp(r'^[0-9a-f]{1,32}$').hasMatch(fileId)
          ? fileId
          : null,
      about: AdminMockAbout.tryParse(j['about']),
    );
  }

  /// The same fields for a picture of [w] x [h].
  AdminFileMeta withSize(int w, int h) => AdminFileMeta(
    media: media ?? 'image',
    w: w,
    h: h,
    durationMs: durationMs,
    caption: caption,
    fileId: fileId,
    about: about,
  );

  /// Only the non-null fields.
  Map<String, Object?> toJson() => {
    'media': ?media,
    'w': ?w,
    'h': ?h,
    'durationMs': ?durationMs,
    'caption': ?caption,
    'fileId': ?fileId,
    'about': ?about?.toJson(),
  };
}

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
    this.meta = const AdminFileMeta(),
    this.preview = false,
    this.mock,
    this.mockName,
    this.version,
    this.base,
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

  /// Optional fields of the computer; old pointers have none.
  final AdminFileMeta meta;

  /// True when the sealed pointer carries "view":"preview" (a live mock the viewer may open).
  final bool preview;

  /// Live mock number 1..999999 and its one-line feature name 1..60 chars; both set or both null; only with view preview.
  final int? mock;
  final String? mockName;

  /// Live-mock version counter 1..2147483647 (only with a valid mock); null on a plain full push.
  final int? version;

  /// 64 lowercase hex: sha256 of the previous version's manifest bytes; set ONLY on a delta push (needs [version]).
  final String? base;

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
    final preview = j['view'] == 'preview';
    final mockRaw = j['mock'];
    final nameRaw = j['mockName'];
    int? mock;
    String? mockName;
    if (preview && mockRaw is int && nameRaw is String) {
      if (adminMockNumberOk(mockRaw) && adminMockNameOk(nameRaw)) {
        mock = mockRaw;
        mockName = nameRaw;
      }
    }
    final versionRaw = j['version'];
    final baseRaw = j['base'];
    int? version;
    String? base;
    var versionBad = false;
    if (mock != null) {
      if (versionRaw != null) {
        if (versionRaw is int && versionRaw >= 1 && versionRaw <= 2147483647) {
          version = versionRaw;
        } else {
          versionBad = true;
        }
      }
      if (baseRaw != null) {
        if (version != null && baseRaw is String && _isHex(baseRaw, 64)) {
          base = baseRaw;
        } else {
          versionBad = true;
        }
      }
    }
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
      meta: AdminFileMeta.fromJson(j),
      // A preview mark without valid mock fields is a normal file.
      preview: mock != null && !versionBad,
      mock: versionBad ? null : mock,
      mockName: versionBad ? null : mockName,
      version: versionBad ? null : version,
      base: versionBad ? null : base,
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
    ...meta.toJson(),
    if (preview) 'view': 'preview',
    if (mock != null) 'mock': mock,
    if (mockName != null) 'mockName': mockName,
    if (version != null) 'version': version,
    if (base != null) 'base': base,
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

/// A live mock number: 1..999999.
bool adminMockNumberOk(int n) => n >= 1 && n <= 999999;

/// 1..60 chars, one line: no control characters, no line or paragraph
/// separator, no bidi control and no zero-width character.
bool adminMockNameOk(String s) {
  if (s.isEmpty || s.length > 60) return false;
  for (final c in s.codeUnits) {
    if (c < 0x20 ||
        c == 0x7f ||
        c == 0x85 ||
        c == 0x2028 ||
        c == 0x2029 ||
        (c >= 0x200b && c <= 0x200f) ||
        (c >= 0x202a && c <= 0x202e) ||
        c == 0x061c ||
        (c >= 0x2060 && c <= 0x2064) ||
        (c >= 0x2066 && c <= 0x2069) ||
        c == 0xfeff) {
      return false;
    }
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

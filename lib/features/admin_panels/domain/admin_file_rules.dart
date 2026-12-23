import 'dart:convert';

const int adminFileMaxBytes = 26214400; // 25 MiB of plaintext

/// The longest caption kept with a file: the Admin Talk box's own limit.
const int adminCaptionMax = 3000;
const int adminFileChunk = 65536;
const int adminFileTag = 16;
const Duration adminFileLife = Duration(days: 7);
const Duration adminFileSkew = Duration(minutes: 5);

/// Ciphertext size of [size] plaintext bytes: size + 16 * max(1, ceil(size / 65536)).
int adminFileCsize(int size) {
  final chunks = (size + adminFileChunk - 1) ~/ adminFileChunk;
  final tagCount = chunks < 1 ? 1 : chunks;
  return size + adminFileTag * tagCount;
}

/// Which way a file travels. [wire] is the JSON text, [aad] the direction byte of the cipher.
enum AdminFileDir {
  up('up', 1),
  down('down', 2);

  const AdminFileDir(this.wire, this.aad);
  final String wire;
  final int aad;
}

/// Where a pointer's expiry stands against a clock.
enum AdminFileExp { ok, expired, tooFar }

/// [exp] is unix seconds. expired when exp <= nowSec; tooFar when exp > nowSec + adminFileLife + adminFileSkew; else ok.
AdminFileExp adminFileExpiry(int exp, DateTime now) {
  final nowSec = now.millisecondsSinceEpoch ~/ 1000;
  if (exp <= nowSec) return AdminFileExp.expired;
  final limit = nowSec + adminFileLife.inSeconds + adminFileSkew.inSeconds;
  if (exp > limit) return AdminFileExp.tooFar;
  return AdminFileExp.ok;
}

/// True when [path] is exactly `<uid>/<32 lowercase hex>` for this exact [uid] (compare uid as a plain string, case-sensitive; use string checks, not a regex built from uid).
bool adminFilePathOk(String path, String uid) {
  final prefix = '$uid/';
  if (!path.startsWith(prefix)) return false;
  final hexPart = path.substring(prefix.length);
  if (hexPart.length != 32) return false;
  for (var i = 0; i < hexPart.length; i++) {
    final c = hexPart.codeUnitAt(i);
    final isDigit = c >= 48 && c <= 57;
    final isLowerHex = c >= 97 && c <= 102;
    if (!isDigit && !isLowerHex) return false;
  }
  return true;
}

/// True when [uid] looks like a lowercase uuid (8-4-4-4-12 lowercase hex).
bool adminFileUuidOk(String uid) {
  if (uid.length != 36) return false;
  // Check hyphens at correct positions
  if (uid[8] != '-' || uid[13] != '-' || uid[18] != '-' || uid[23] != '-') {
    return false;
  }
  for (var i = 0; i < 36; i++) {
    if (i == 8 || i == 13 || i == 18 || i == 23) {
      continue;
    }
    final c = uid.codeUnitAt(i);
    final isDigit = c >= 48 && c <= 57;
    final isLowerHex = c >= 97 && c <= 102;
    if (!isDigit && !isLowerHex) return false;
  }
  return true;
}

/// The whole rule for a down pointer's [path]: [bridgeUid] (read only from the sealed snapshot) must be known, a lowercase uuid and not [ownUid] (the phone's own uid, when known), and [path] must be exactly `<bridgeUid>/<32 lowercase hex>`.
bool adminDownPathOk(String path, {String? bridgeUid, String? ownUid}) {
  if (bridgeUid == null || !adminFileUuidOk(bridgeUid)) return false;
  if (bridgeUid == ownUid) return false;
  return adminFilePathOk(path, bridgeUid);
}

/// A name safe to show: removes ASCII control chars (<0x20, 0x7f), C1 controls (0x80-0x9f), '/' and '\', and the direction marks U+200E U+200F U+202A..U+202E U+2066..U+2069; trims spaces; cuts to at most 255 UTF-8 bytes without splitting a character. May return ''.
String adminFileDisplayName(String raw) {
  final buffer = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final c = raw.codeUnitAt(i);
    // Skip ASCII control chars (<0x20, 0x7f)
    if (c < 0x20 || c == 0x7f) continue;
    // Skip C1 controls (0x80-0x9f)
    if (c >= 0x80 && c <= 0x9f) continue;
    // Skip '/' and '\'
    if (c == 47 || c == 92) continue;
    // Skip direction marks
    if (c == 0x200E ||
        c == 0x200F ||
        (c >= 0x202A && c <= 0x202E) ||
        (c >= 0x2066 && c <= 0x2069)) {
      continue;
    }
    buffer.writeCharCode(c);
  }
  final trimmed = buffer.toString().trim();
  if (trimmed.isEmpty) return '';
  // Cut to at most 255 UTF-8 bytes without splitting a character
  final bytes = utf8.encode(trimmed);
  if (bytes.length <= 255) return trimmed;
  // Find the largest prefix that fits in 255 bytes
  var byteCount = 0;
  final sb = StringBuffer();
  for (final rune in trimmed.runes) {
    final candidate = String.fromCharCode(rune);
    final candidateLen = utf8.encode(candidate).length;
    if (byteCount + candidateLen > 255) break;
    byteCount += candidateLen;
    sb.write(candidate);
  }
  return sb.toString();
}

/// The lower-case extension (with the dot) of [name] when it is 1..8 chars of a-z0-9 after the LAST dot and the dot is not the first char; else ''. e.g. 'a.PDF' -> '.pdf', '.hidden' -> '', 'x.tar.gz' -> '.gz', 'a.b c' -> ''.
String adminFileExtension(String name) {
  if (name.isEmpty) return '';
  final lastDot = name.lastIndexOf('.');
  if (lastDot <= 0) return '';
  final ext = name.substring(lastDot + 1).toLowerCase();
  if (ext.isEmpty || ext.length > 8) return '';
  for (var i = 0; i < ext.length; i++) {
    final c = ext.codeUnitAt(i);
    final isDigit = c >= 48 && c <= 57;
    final isLowerAlpha = c >= 97 && c <= 122;
    if (!isDigit && !isLowerAlpha) return '';
  }
  return '.$ext';
}

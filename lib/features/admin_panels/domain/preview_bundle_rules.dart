/// Maximum number of files allowed in a preview bundle.
const int previewMaxFiles = 64;

/// Maximum size (in bytes) for a single file in a preview bundle.
const int previewMaxFileBytes = 12 * 1024 * 1024;

/// Maximum total size (in bytes) for all files in a preview bundle.
const int previewMaxTotalBytes = 32 * 1024 * 1024;

/// Maximum length (in characters) for a file name in a preview bundle.
const int previewMaxNameChars = 200;

/// Maximum directory depth allowed for files in a preview bundle.
const int previewMaxDepth = 8;

/// Set of file names that must be present in a valid preview bundle.
const Set<String> previewRequiredFiles = {
  'index.html',
  'flutter_bootstrap.js',
  'flutter.js',
  'main.dart.js',
};

/// Map of file extensions (lower-case) to their MIME types.
const Map<String, String> previewMimes = {
  'html': 'text/html; charset=utf-8',
  'js': 'text/javascript',
  'wasm': 'application/wasm',
  'json': 'application/json',
  'bin': 'application/octet-stream',
  'frag': 'application/octet-stream',
  'ttf': 'font/ttf',
  'otf': 'font/otf',
  'woff2': 'font/woff2',
  'png': 'image/png',
  'webp': 'image/webp',
};

/// Reasons why a preview bundle might be refused.
enum PreviewRefusal {
  badZip,
  badName,
  badExtension,
  duplicate,
  tooMany,
  tooBig,
  notRegular,
  encrypted,
  method,
  missingRequired,
  missingBase,
  writeFailed,
  badSource,
  needsFullPush,
}

/// Exception thrown when a preview bundle is refused.
final class PreviewRefused implements Exception {
  const PreviewRefused(this.reason);

  /// The reason for the refusal.
  final PreviewRefusal reason;

  @override
  String toString() => 'PreviewRefused(${reason.name})';
}

/// A bundle unpacked on disk.
///
/// [dir] is the absolute folder; [files] maps each bundle name
/// (as in the zip, e.g. 'assets/FontManifest.json') to its absolute
/// path on disk.
final class PreviewBundle {
  const PreviewBundle({required this.dir, required this.files});

  /// The absolute directory path where the bundle was unpacked.
  final String dir;

  /// Maps bundle file names to their absolute paths on disk.
  final Map<String, String> files;
}

/// Returns the MIME type for [name] by its exact lower-case extension.
///
/// The extension is the text after the last '.' of the last '/' part. No dot,
/// an upper-case letter in the extension or an extension outside
/// [previewMimes] gives null.
String? previewMimeFor(String name) {
  final fileName = name.substring(name.lastIndexOf('/') + 1);
  final lastDot = fileName.lastIndexOf('.');
  if (lastDot == -1) return null;
  return previewMimes[fileName.substring(lastDot + 1)];
}

final RegExp _partRe = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9._-]*$');

/// True when [raw] (a zip entry name exactly as stored, not yet joined to any folder) is safe and allowed.
bool previewNameOk(String raw) {
  if (raw.isEmpty || raw.length > previewMaxNameChars) return false;
  final parts = raw.split('/');
  if (parts.length > previewMaxDepth) return false;
  if (!parts.every(_partRe.hasMatch)) return false;
  final lower = raw.toLowerCase();
  if (lower.contains('service_worker') || lower.contains('worklet')) {
    return false;
  }
  return previewMimeFor(raw) != null;
}

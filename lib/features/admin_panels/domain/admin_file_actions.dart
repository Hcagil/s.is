/// What the phone does with a received Talk file besides opening it in another app.
/// Never throws: every method answers null or false on any failure.
abstract interface class AdminFileActions {
  /// The whole file as text, or null when it is missing, over [maxTextBytes] or not valid UTF-8.
  Future<String?> readText(String path);

  /// Opens the phone's share sheet with the file. False when it could not be started.
  Future<bool> share(String path);

  /// Copies the file into the phone's Downloads folder under [name]. False on any failure.
  Future<bool> saveToDownloads(String path, String name);
}

/// Largest file the text viewer reads (2 MB).
const int maxTextBytes = 2 * 1024 * 1024;

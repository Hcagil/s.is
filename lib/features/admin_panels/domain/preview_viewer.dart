/// An open live preview: [entryUri] is the only page the viewer may load.
abstract interface class PreviewHandle {
  /// The loopback address of the preview's first page.
  Uri get entryUri;

  /// Completes when the server failed after it started; the viewer then closes.
  Future<void> get failed;

  /// Stops the server and deletes the unpacked files. Safe to call twice.
  Future<void> close();
}

/// Opens the preview held in the received file at the given path.
/// Throws PreviewRefused when the file is not a valid preview.
typedef PreviewOpener = Future<PreviewHandle> Function(String zipPath);

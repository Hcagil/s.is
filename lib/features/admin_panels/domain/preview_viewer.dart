import 'admin_design_marks.dart';

/// An open live preview: [entryUri] is the only page the viewer may load.
abstract interface class PreviewHandle {
  /// The loopback address of the preview's first page.
  Uri get entryUri;

  /// Completes when the server failed after it started; the viewer then closes.
  Future<void> get failed;

  /// Stops the server and deletes the unpacked files. Safe to call twice.
  Future<void> close();
}

/// A preview whose pack declares screens to be marked right or wrong.
abstract interface class PreviewMarksHandle implements PreviewHandle {
  /// The pack's subjects, or null: this preview has no marks.
  List<AdminDesignSubject>? get subjects;

  /// Whether [failed] came from a dead web view renderer (the owner is told).
  bool get viewerCrashed;
}

/// Opens the preview held in the received file at the given path.
/// Throws PreviewRefused when the file is not a valid preview.
typedef PreviewOpener = Future<PreviewHandle> Function(String zipPath);

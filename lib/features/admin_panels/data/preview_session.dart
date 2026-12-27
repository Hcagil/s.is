import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/admin_design_marks.dart';
import '../domain/preview_bundle_rules.dart';
import '../domain/preview_viewer.dart';
import 'preview_server.dart';
import 'preview_unpacker.dart';

/// One open preview. Only one exists at a time: opening another closes the first.
final class PreviewSession implements PreviewMarksHandle {
  PreviewSession._(this._server, this._dir, this.subjects)
    : _entryUri = _server.entryUri;
  @override
  final List<AdminDesignSubject>? subjects;
  @override
  bool viewerCrashed = false;
  final PreviewServer _server;
  final String _dir;
  final Uri _entryUri;
  final Completer<void> _failed = Completer<void>();
  Future<void>? _closing;
  static PreviewSession? _current;

  @override
  Uri get entryUri => _entryUri;

  @override
  Future<void> get failed => _failed.future;

  static const Duration _openTimeout = Duration(seconds: 30);
  static Future<void> _queue = Future<void>.value();

  /// The web view's renderer died: the open preview has failed.
  static void viewerFailed() {
    final current = _current;
    if (current != null && !current._failed.isCompleted) {
      current.viewerCrashed = true;
      current._failed.complete();
    }
  }

  /// [zipPath] must be a file inside `<app support>/admin_files/in/` (checked on the real path, symlinks resolved). Calls run one after another, so only one preview is ever open: a later call closes the earlier one once its own open worked. [root] is for tests only.
  static Future<PreviewHandle> open(
    String zipPath, {
    Future<Directory> Function()? root,
  }) {
    final run = _queue.then((_) {
      final token = _OpenToken();
      final opening = _open(zipPath, root: root, token: token);
      return opening.timeout(
        _openTimeout,
        onTimeout: () {
          token.cancelled = true;
          // The late result must not stay open: close it when it arrives.
          opening.then((h) => h.close(), onError: (Object _) {});
          throw TimeoutException('preview open');
        },
      );
    });
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// One open, never called directly.
  static Future<PreviewHandle> _open(
    String zipPath, {
    Future<Directory> Function()? root,
    required _OpenToken token,
  }) async {
    if (token.cancelled) throw TimeoutException('preview open');
    final base = (await (root ?? getApplicationSupportDirectory)()).path;
    final inDir = p.join(base, 'admin_files', 'in');
    final String real;
    final String inReal;
    try {
      real = await File(zipPath).resolveSymbolicLinks();
      inReal = await Directory(inDir).resolveSymbolicLinks();
    } on FileSystemException {
      throw const PreviewRefused(PreviewRefusal.badSource);
    }
    if (!p.isWithin(inReal, real)) {
      throw const PreviewRefused(PreviewRefusal.badSource);
    }

    final bundle = await unpackPreview(
      zipPath: real,
      viewRoot: p.join(base, 'admin_files', 'view'),
    );
    PreviewSession? session;
    try {
      final server = await PreviewServer.start(
        bundle,
        onError: () {
          if (session != null && !session._failed.isCompleted) {
            session._failed.complete();
          }
        },
      );
      final index = await File(bundle.files['index.html']!).readAsString();
      session = PreviewSession._(
        server,
        bundle.dir,
        adminDesignSubjects(index),
      );
    } catch (_) {
      await deletePreviewDir(bundle.dir);
      rethrow;
    }
    if (token.cancelled) {
      // Too late: the caller gave up. Close it and drop it; _current stays.
      await session.close();
      throw TimeoutException('preview open');
    }
    // The earlier preview closes only now, so a failed open leaves it open.
    final previous = _current;
    _current = session;
    await previous?.close();
    return session;
  }

  /// Start-up sweep: deletes every leftover unpacked preview.  [root] for tests only.
  static Future<void> sweep({Future<Directory> Function()? root}) async {
    final base = (await (root ?? getApplicationSupportDirectory)()).path;
    await deletePreviewDir(p.join(base, 'admin_files', 'view'));
    await deletePreviewDir(p.join(base, 'admin_files', 'mrg'));
  }

  /// Stops the server first, then deletes the folder; the second call returns the first call's future.
  @override
  Future<void> close() => _closing ??= _doClose();

  Future<void> _doClose() async {
    if (identical(_current, this)) _current = null;
    try {
      await _server.stop();
    } finally {
      await deletePreviewDir(_dir);
    }
  }
}

class _OpenToken {
  bool cancelled = false;
}

import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../domain/attachment.dart';
import '../domain/attachment_ref.dart';

/// Photos kept in the app's cache directory, one file per storage path.
/// The OS may clear that directory when space runs low; a missing photo
/// is simply downloaded again.
final class FileAttachmentCache implements AttachmentCache {
  FileAttachmentCache({Future<Directory> Function()? root})
    : _root = root ?? getApplicationCacheDirectory;

  // ponytail: no size cap; the OS clears the cache directory under storage
  // pressure. Add LRU eviction if the cache is ever reported large.
  final Future<Directory> Function() _root;

  Future<Directory> _dir() async =>
      Directory('${(await _root()).path}/attachments');

  // Removed in this run: a download that ends late must not bring one back.
  final _removed = <String>{};

  // One flat file per storage path; encodeComponent keeps '/' out of the name. A locked file's key is no part of it.
  Future<File> _file(String path) async =>
      File('${(await _dir()).path}/${Uri.encodeComponent(_plain(path))}');

  static String _plain(String path) => AttachmentRef.parse(path).path;

  bool _isRemoved(String plain) =>
      _removed.contains(plain) ||
      ((plain.endsWith('.s') || plain.endsWith('.t')) &&
          _removed.contains(plain.substring(0, plain.length - 2)));

  @override
  Future<Uint8List?> read(String path) async {
    final f = await _file(path);
    try {
      return await f.readAsBytes();
    } on FileSystemException {
      return null; // not cached
    }
  }

  @override
  Future<void> write(String path, Uint8List bytes) async {
    try {
      final file = await _file(path);
      await file.parent.create(recursive: true);
      // Written aside, then renamed: a half-written file is never read as a
      // photo.
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes);
      await part.rename(file.path);
      // Asked after the rename: a remove() before this line is seen here, a later one deletes the file itself.
      if (_isRemoved(_plain(path))) await file.delete();
    } on FileSystemException {
      // A full disk only costs the cache.
    }
  }

  @override
  Future<void> remove(String path) async {
    _removed.add(_plain(path));
    final file = await _file(path);
    // With its small copy and its notification picture or video cover, and the .part a kill in the middle of a write left.
    for (final end in ['', '.s', '.t', '.part', '.s.part', '.t.part']) {
      try {
        await File('${file.path}$end').delete();
      } on FileSystemException {
        // Not cached here: nothing to forget.
      }
    }
  }

  @override
  Future<void> clear() async {
    _removed.clear();
    try {
      final d = await _dir();
      if (await d.exists()) await d.delete(recursive: true);
    } on FileSystemException {
      // Nothing to clear, or nothing that can be.
    }
  }
}

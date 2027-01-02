import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../../../data/crypto/rust/api/admin_file_crypto.dart';
import '../domain/admin_file.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';

/// [AdminFileTransfer] backed by Supabase storage for admin files.
final class SupabaseAdminFileTransfer implements AdminFileTransfer {
  SupabaseAdminFileTransfer(
    this._client, {
    this._uid,
    this._token,
    Future<Directory> Function()? root,
    Future<Directory> Function()? pickerRoot,
    http.Client Function()? httpClient,
    DateTime Function()? clock,
  }) : _root = root ?? getApplicationSupportDirectory,
       _pickerRoot = pickerRoot ?? getApplicationDocumentsDirectory,
       _httpClient = httpClient ?? http.Client.new,
       _clock = clock ?? DateTime.now;

  /// A transfer that moves no bytes for this long has failed (the total time has no limit).
  static const _stallLimit = Duration(seconds: 60);

  final SupabaseClient _client;

  /// Where the user id and the bearer token come from when this client has no sign-in (the direct tunnel client); null = the client's own session.
  final String? Function()? _uid;
  final String? Function()? _token;

  String? _userId() => _uid != null ? _uid() : _client.auth.currentUser?.id;
  String _bearer() =>
      (_token != null ? _token() : _client.auth.currentSession?.accessToken) ??
      '';
  final Future<Directory> Function() _root;
  final Future<Directory> Function() _pickerRoot;
  final http.Client Function() _httpClient;
  final DateTime Function() _clock;

  @override
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  }) async {
    final uid = _userId();
    if (uid == null) return const Err(DeniedFailure());

    late final int size;
    // The error text can hold the file name, so never log or show it.
    try {
      size = await File(srcPath).length();
    } catch (_) {
      return const Err(NotAllowedFailure());
    }

    if (size > adminFileMaxBytes) return const Err(NotAllowedFailure());

    final key = _randomBytes(32);
    final objectPath = '$uid/${_hex(16)}';

    final tmpDir = await _dir('tmp');
    final tmpPath = '${tmpDir.path}/${_hex(16)}.up';
    final tmp = File(tmpPath);

    AdminFileSealed sealed;
    try {
      sealed = await adminFileEncrypt(
        srcPath: srcPath,
        dstPath: tmpPath,
        key: key,
        dir: AdminFileDir.up.aad,
      );
    } catch (e) {
      return Err(_readable(e));
    }

    if (sealed.csize.toInt() != adminFileCsize(size)) {
      await _quiet(deleteFile(tmpPath));
      return const Err(NotAllowedFailure());
    }

    try {
      await _uploadAdminFile(tmp, objectPath, onProgress);
    } catch (e) {
      return Err(_readable(e));
    } finally {
      await _quiet(deleteFile(tmpPath));
    }

    final shown = adminFileDisplayName(name);
    return Ok(
      AdminFilePointer(
        dir: AdminFileDir.up,
        path: objectPath,
        key: base64Encode(key),
        size: size,
        csize: adminFileCsize(size),
        digest: sealed.digest,
        name: shown.isEmpty ? 'file' : shown,
        mime: mime.isEmpty ? 'application/octet-stream' : mime,
        exp: _clock().millisecondsSinceEpoch ~/ 1000 + adminFileLife.inSeconds,
        conv: conv,
        text: text,
      ),
    );
  }

  @override
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  }) async {
    try {
      final uid = _userId();
      if (uid == null) return const Err(DeniedFailure());

      final key = p.keyBytes;
      if (key == null) return const Err(NotAllowedFailure(reason: 'no_key'));

      if (p.dir != AdminFileDir.down) {
        return const Err(NotAllowedFailure(reason: 'not_down'));
      }
      if (adminFileExpiry(p.exp, _clock()) != AdminFileExp.ok) {
        return Err(
          NetworkFailure.localized(
            (s) => s.failFileUnavailable,
            reason: 'expired',
          ),
        );
      }

      if (!adminDownPathOk(p.path, bridgeUid: bridgeUid, ownUid: uid)) {
        return Err(
          NotAllowedFailure(
            reason: bridgeUid == null ? 'no_bridge_uid' : 'bad_path',
          ),
        );
      }

      final client = _httpClient();
      final tmpDir = await _dir('tmp');
      final tmpPath = '${tmpDir.path}/${_hex(16)}.dl';
      final tmp = File(tmpPath);
      final sink = tmp.openWrite();
      var received = 0;
      String? dest;

      try {
        final request = http.Request(
          'GET',
          Uri.parse(
            '${_client.storage.url}/object/authenticated/admin-files/${p.path}',
          ),
        );
        request.headers.addAll(_client.storage.headers);
        final bearer = _bearer();
        request.headers['Authorization'] = 'Bearer $bearer';

        final response = await client.send(request).timeout(_stallLimit);
        if (response.statusCode != 200) {
          try {
            await sink.close();
          } catch (_) {}
          await _quiet(deleteFile(tmpPath));
          // Without a token "not found" may only mean "may not see": try again.
          final gone = bearer.isNotEmpty && await _isGone(response);
          return Err(
            NetworkFailure.localized(
              (s) => s.failFileUnavailable,
              reason: gone ? 'gone' : 'http_${response.statusCode}',
            ),
          );
        }

        if (response.contentLength != null &&
            response.contentLength! > p.csize) {
          await sink.close();
          await _quiet(deleteFile(tmpPath));
          return const Err(NotAllowedFailure(reason: 'size'));
        }

        await for (final chunk in response.stream.timeout(_stallLimit)) {
          received += chunk.length;
          if (received > p.csize) {
            await sink.close();
            await _quiet(deleteFile(tmpPath));
            return const Err(NotAllowedFailure(reason: 'size'));
          }
          sink.add(chunk);
          if (p.csize > 0 && onProgress != null) {
            onProgress(received / p.csize);
          }
        }
        await sink.close();

        if (received != p.csize) {
          await _quiet(deleteFile(tmpPath));
          return const Err(NotAllowedFailure(reason: 'size'));
        }

        final inDir = await _dir('in');
        final target = '${inDir.path}/${_hex(16)}${adminFileExtension(p.name)}';
        final part = '${tmpDir.path}/${_hex(16)}.part';
        dest = part;
        final BigInt actualSize;
        try {
          actualSize = await adminFileDecrypt(
            srcPath: tmpPath,
            dstPath: part,
            key: key,
            dir: AdminFileDir.down.aad,
            csize: BigInt.from(p.csize),
            digest: p.digest,
          );
        } catch (_) {
          await _quiet(deleteFile(part));
          await _quiet(deleteFile(tmpPath));
          return const Err(NotAllowedFailure(reason: 'decrypt'));
        }

        if (actualSize.toInt() != p.size) {
          await _quiet(deleteFile(part));
          await _quiet(deleteFile(tmpPath));
          return const Err(NotAllowedFailure(reason: 'size'));
        }

        await File(part).rename(target);
        dest = target;
        await _quiet(deleteFile(tmpPath));
        await _quiet(deleteObject(p.path));
        return Ok(target);
      } catch (e) {
        // Not awaited: a close inside a catch must never hang (check_pattern rule 4).
        sink.close().ignore();
        await _quiet(deleteFile(tmpPath));
        final d = dest;
        if (d != null) await _quiet(deleteFile(d));
        return Err(_readable(e));
      } finally {
        client.close();
      }
    } catch (e) {
      return Err(_readable(e));
    }
  }

  // Errors carry paths and keys: never keep or log them, only the Failure type.
  @override
  Future<void> deleteObject(String path) async {
    try {
      await _client.storage
          .from('admin-files')
          .remove([path])
          .timeout(_stallLimit);
    } catch (_) {
      throw NetworkFailure.localized((s) => s.failFileUnavailable);
    }
  }

  @override
  Future<Result<String>> keepSent(String srcPath) async {
    try {
      final dir = await _dir('sent');
      final target =
          '${dir.path}/${_hex(16)}${adminFileExtension(p.basename(srcPath))}';
      await File(srcPath).copy(target);
      try {
        await deleteFile(srcPath);
        // deleteFile returns quietly for a path outside its folders: that is still a failed delete.
        if (await File(srcPath).exists()) throw const SessionStoreFailure();
      } catch (e) {
        await _quiet(deleteFile(target));
        return Err(_readable(e));
      }
      return Ok(target);
    } catch (e) {
      return Err(_readable(e));
    }
  }

  @override
  Future<void> deleteFile(String path) async {
    if (!await _deletable(path)) {
      dev.log(
        'admin file delete refused: outside the allowed folders',
        name: 'sis.adminFiles',
      );
      return;
    }
    try {
      await File(path).delete();
    } on PathNotFoundException {
      return;
    } catch (_) {
      throw const SessionStoreFailure();
    }
  }

  /// True only for the storage server's "Object not found" (HTTP 400, statusCode 404 inside). The body is never kept or logged.
  Future<bool> _isGone(http.StreamedResponse response) async {
    if (response.statusCode != 400) return false;
    try {
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(_stallLimit)) {
        bytes.addAll(chunk);
        if (bytes.length > 4096) return false;
      }
      final map = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      return '${map['statusCode']}' == '404' &&
          (map['error'] == 'not_found' || map['message'] == 'Object not found');
    } catch (_) {
      return false;
    }
  }

  /// True when [path] has no `..` part and, after normalising and resolving
  /// symlinks where the file exists, lies inside the admin files folder or the
  /// picker's copy folder.
  Future<bool> _deletable(String path) async {
    if (p.split(path).contains('..')) return false;
    final file = File(path);
    var real = p.normalize(file.absolute.path);
    try {
      if (await file.exists()) real = await file.resolveSymbolicLinks();
    } on FileSystemException {
      return false;
    }
    final roots = [Directory(p.join((await _root()).path, 'admin_files'))];
    try {
      roots.add(Directory(p.join((await _pickerRoot()).path, 'files')));
    } catch (_) {
      // No picker folder known (a unit test without the plugin): only the
      // admin files folder is allowed.
    }
    for (final root in roots) {
      var base = p.normalize(root.absolute.path);
      try {
        if (await root.exists()) base = await root.resolveSymbolicLinks();
      } on FileSystemException {
        continue;
      }
      if (p.isWithin(base, real)) return true;
    }
    return false;
  }

  @override
  Future<void> wipe() async {
    // share_plus leaves the decrypted copy in cacheDir/share_plus; best effort.
    await _quiet(() async {
      final share = Directory(
        p.join((await getTemporaryDirectory()).path, 'share_plus'),
      );
      if (await share.exists()) await share.delete(recursive: true);
    }());
    try {
      final root = await _root();
      final dir = Directory('${root.path}/admin_files');
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      throw const SessionStoreFailure();
    }
  }

  /// Best-effort cleanup inside upload and receive: a failed delete must not change their result.
  Future<void> _quiet(Future<void> step) async {
    try {
      await step;
    } catch (e) {
      dev.log(
        'admin files cleanup failed: ${e.runtimeType}',
        name: 'sis.adminFiles',
      );
    }
  }

  Future<void> _uploadAdminFile(
    File file,
    String path,
    void Function(double fraction)? onProgress,
  ) async {
    final client = _httpClient();
    final stalled = Completer<Never>();
    Timer? timer;
    void alive() {
      timer?.cancel();
      timer = Timer(_stallLimit, () {
        if (!stalled.isCompleted) {
          stalled.completeError(TimeoutException('upload stalled'));
        }
      });
    }

    try {
      final total = await file.length();
      var sent = 0;
      final request =
          http.MultipartRequest(
              'POST',
              Uri.parse('${_client.storage.url}/object/admin-files/$path'),
            )
            ..headers.addAll(_client.storage.headers)
            ..headers['Authorization'] = 'Bearer ${_bearer()}'
            ..headers['x-upsert'] = 'false'
            ..files.add(
              http.MultipartFile(
                '',
                file.openRead().map((chunk) {
                  alive();
                  sent += chunk.length;
                  if (total > 0) onProgress?.call(sent / total);
                  return chunk;
                }),
                total,
                filename: 'blob',
              ),
            );
      alive();
      // Future.any drops the loser's later error; client.close() below aborts the request.
      final response = await Future.any([
        client.send(request).then(http.Response.fromStream),
        stalled.future,
      ]);
      if (response.statusCode >= 200 && response.statusCode < 300) return;
      throw StorageException(
        'Upload failed',
        statusCode: '${response.statusCode}',
      );
    } finally {
      timer?.cancel();
      client.close();
    }
  }

  /// The direct client has its own token getter: its errors are logged by type only.
  Failure _readable(Object e) => readableFailure(e, typeOnly: _token != null);

  Future<Directory> _dir(String sub) async {
    final dir = _adminDir(await _root(), sub);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  List<int> _randomBytes(int n) {
    final r = Random.secure();
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  String _hex(int n) {
    return _randomBytes(n)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }
}

/// A folder of this module under the app's support directory.
Directory _adminDir(Directory root, String sub) =>
    Directory(p.join(root.path, 'admin_files', sub));

/// Deletes the sealed or half-opened files in `<support>/admin_files/tmp` that were last changed before [before] (the app's start): a killed transfer leaves them. Only this module's names. Never throws; logs only the error type.
Future<void> sweepAdminTmp({
  required DateTime before,
  Future<Directory> Function()? root,
}) async {
  void failed(Object e) =>
      dev.log('tmp sweep failed: ${e.runtimeType}', name: 'sis.adminFiles');
  try {
    final rootDir = await (root ?? getApplicationSupportDirectory)();
    final dir = _adminDir(rootDir, 'tmp');
    if (!await dir.exists()) return;
    // File times have whole seconds: a file of this second is not older.
    final cut = DateTime.fromMillisecondsSinceEpoch(
      before.millisecondsSinceEpoch ~/ 1000 * 1000,
    );
    final ours = RegExp(r'^[0-9a-f]{32}\.(up|dl|part)$');
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File || !ours.hasMatch(p.basename(entity.path))) continue;
      try {
        if ((await entity.lastModified()).isBefore(cut)) await entity.delete();
      } catch (e) {
        failed(e);
      }
    }
  } catch (e) {
    failed(e);
  }
}

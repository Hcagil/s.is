import 'dart:developer';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../../../data/sis_http_client.dart';
import '../domain/attachment.dart';
import '../domain/attachment_ref.dart';
import '../domain/locked_files.dart';
import 'attachment_upload.dart';
import 'link_image_shrink.dart';
import 'rust_chat_file_crypto.dart';

/// [LockedFileRepository] over the attachments bucket. The server is told octet-stream and gets bytes that say nothing.
final class SupabaseLockedFileRepository implements LockedFileRepository {
  SupabaseLockedFileRepository(
    this._client,
    this._cache, {
    this._crypto = const RustChatFileCrypto(),
    http.Client Function()? httpClient,
  }) : _send = AttachmentUpload(
         _client,
         httpClient ?? (() => SisHttpClient(http.Client())),
       );

  final SupabaseClient _client;
  final AttachmentCache _cache;
  final ChatFileCrypto _crypto;
  final AttachmentUpload _send;

  @override
  Future<Result<void>> upload(
    AttachmentRef ref,
    LockedFile file, {
    void Function(double fraction)? onProgress,
  }) async {
    if (ref.key == null) return const Err(DeniedFailure());
    try {
      switch (file) {
        case LockedPhoto(:final bytes):
          await _put(ref, bytes);
          await _beside(
            ref,
            '.t',
            () => shrinkLinkImage(bytes, width: 480, maxBytes: 65536),
          );
          await _beside(ref, '.s', () => shrinkToLongSide(bytes));
        case LockedPicture(:final bytes):
          await _put(ref, bytes);
        case LockedSticker():
          return const Err(DeniedFailure()); // read by the sender first
        case LockedDocument(:final path, :final coverPath, :final cover):
          if (coverPath != null || cover != null) {
            await _beside(
              ref,
              '.t',
              () async => cover ?? await File(coverPath!).readAsBytes(),
            );
          }
          final sealed = File('$path.locked');
          try {
            await _crypto.lockFile(ref, path, sealed.path);
            await _send(ref.path, sealed, onProgress);
          } finally {
            try {
              if (sealed.existsSync()) await sealed.delete();
            } on FileSystemException {
              // Left for the folder's own cleaning; it is locked.
            }
          }
      }
      return const Ok(null);
    } catch (e) {
      return Err(switch (e) {
        // First: storage answers an expired sign-in with the status of a refusal.
        _ when serverBusy(e) != null => readableFailure(e),
        StorageException(:final statusCode)
            when statusCode == '401' || statusCode == '403' =>
          const DeniedFailure(),
        _ => readableFailure(e),
      });
    }
  }

  /// Locks and stores [bytes]; the sender keeps the readable picture, so it is never fetched back.
  Future<void> _put(AttachmentRef ref, Uint8List bytes) async {
    final sealed = await _crypto.lock(ref, bytes);
    try {
      await _client.storage
          .from('attachments')
          .uploadBinary(
            ref.path,
            sealed,
            fileOptions: const FileOptions(
              contentType: 'application/octet-stream',
            ),
          );
    } on StorageException catch (e) {
      if (e.statusCode != '409') rethrow; // 409: an earlier try got through
    }
    await _cache.write(ref.path, bytes);
  }

  /// A picture next to the file. Best effort: without it the photo is shown from the full file and the notification has none.
  Future<void> _beside(
    AttachmentRef ref,
    String suffix,
    Future<Uint8List?> Function() make,
  ) async {
    try {
      final bytes = await make();
      if (bytes != null) await _put(ref.beside(suffix), bytes);
    } catch (e) {
      log(
        'locked file: picture not stored: ${e.runtimeType}',
        name: 'sis.data',
        level: 900,
      );
    }
  }
}

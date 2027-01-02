import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// The streaming upload of a chat's files.
final class AttachmentUpload {
  const AttachmentUpload(this._client, this._http);

  final SupabaseClient _client;
  final http.Client Function() _http;

  /// Uploads [file] to the private `attachments` bucket at [path], streaming
  /// so [onProgress] can report 0..1 (the storage client has no progress
  /// callback). Always octet-stream (MultipartFile's default): the bucket
  /// serves objects as-is, so a scripted type must never be stored; the real
  /// type travels in attachment_mime. An object that is already there from an
  /// earlier attempt of the same send (409) is success.
  Future<void> call(
    String path,
    File file, [
    void Function(double fraction)? onProgress,
  ]) async {
    final client = _http();
    try {
      final total = await file.length();
      var sent = 0;
      final request =
          http.MultipartRequest(
              'POST',
              Uri.parse('${_client.storage.url}/object/attachments/$path'),
            )
            ..headers.addAll(_client.storage.headers)
            // The client-wide headers may carry only the publishable key (not
            // a JWT: storage answers "Invalid Compact JWS"); the storage
            // policies need the signed-in member's access token.
            ..headers['Authorization'] =
                'Bearer ${_client.auth.currentSession?.accessToken ?? ''}'
            ..headers['x-upsert'] = 'false'
            ..fields['cacheControl'] = '3600'
            ..files.add(
              http.MultipartFile(
                '',
                file.openRead().map((chunk) {
                  sent += chunk.length;
                  if (total > 0) onProgress?.call(sent / total);
                  return chunk;
                }),
                total,
                filename: 'file',
              ),
            );
      final response = await http.Response.fromStream(
        await client.send(request),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) return;
      String? code;
      var message = response.body;
      try {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          code = data['statusCode']?.toString();
          message = data['message'] as String? ?? message;
        }
      } catch (_) {}
      code ??= '${response.statusCode}';
      if (code == '409') return;
      throw StorageException(message, statusCode: code);
    } finally {
      client.close();
    }
  }
}

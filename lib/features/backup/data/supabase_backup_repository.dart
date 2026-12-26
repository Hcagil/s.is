import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/postgrest_retry.dart';
import '../domain/backup_server.dart';

/// [BackupRemote] over the backup_* functions. No error detail leaves here.
final class SupabaseBackupRepository implements BackupRemote {
  SupabaseBackupRepository(this._client);
  final SupabaseClient _client;

  Future<T> _call<T>(Future<T> Function() body) async {
    try {
      return await body().timeout(const Duration(seconds: 30));
    } on PostgrestException catch (e) {
      throw BackupServerException(switch (e.code) {
        'BKUP1' => BackupServerError.changed,
        'RLMT1' => BackupServerError.limit,
        '40P01' => BackupServerError.deadlock,
        '22023' => BackupServerError.badInput,
        _ => BackupServerError.other,
      });
    } on TimeoutException {
      throw const BackupServerException(BackupServerError.offline);
    } on ClientException {
      throw const BackupServerException(BackupServerError.offline);
    } on IOException {
      throw const BackupServerException(BackupServerError.offline);
    } on BackupServerException {
      rethrow;
    } catch (_) {
      throw const BackupServerException(BackupServerError.other);
    }
  }

  @override
  Future<List<BackupVersion>> state() => _call(() async {
    final dynamic result = await _client.rpc('backup_state');
    return (result as List<dynamic>).map((row) {
      final keyId = base64Decode(row['key_id'] as String);
      if (keyId.length != 16) {
        throw const BackupServerException(BackupServerError.other);
      }
      return BackupVersion(
        version: row['version'] as int,
        keyId: keyId,
        current: row['is_current'] as bool,
        closing: row['erase_at'] != null,
      );
    }).toList();
  });

  @override
  Future<int> start(Uint8List keyId, int? seen) => _call(() async {
    final dynamic result = await _client.rpc(
      'backup_start',
      params: {'p_key_id': base64Encode(keyId), 'p_seen': seen},
    );
    return result as int;
  });

  @override
  Future<List<BackupAnswer>> put(int version, List<BackupPutRow> rows) =>
      _call(() async {
        final dynamic result = await _client.rpc(
          'backup_put',
          params: {
            'p_version': version,
            'p_rows': [
              for (final row in rows)
                {
                  'message': row.message,
                  'kind': row.kind.name,
                  'actor': row.actor,
                  'hash': base64Encode(row.hash),
                  'data': base64Encode(row.data),
                },
            ],
          },
        );
        return (result as List<dynamic>).map((row) {
          return BackupAnswer(
            message: row['message'] as String,
            actor: row['actor'] as String,
            result: BackupPutResult.values.byName(row['result'] as String),
          );
        }).toList();
      });

  @override
  Future<List<BackupStoredRow>> get(int version, List<String> messageIds) =>
      _call(() async {
        final dynamic result = await _client.rpc(
          'backup_get',
          params: {'p_version': version, 'p_messages': messageIds},
        );
        return (result as List<dynamic>).map((row) {
          return BackupStoredRow(
            message: row['message'] as String,
            actor: row['actor'] as String,
            hash: base64Decode(row['hash'] as String),
            data: base64Decode(row['data'] as String),
          );
        }).toList();
      });

  @override
  Future<List<BackupLockedRow>> locked(List<String> messageIds) =>
      _call(() async {
        if (messageIds.isEmpty) return <BackupLockedRow>[];
        final rows = await _client
            .from('messages')
            .select(
              'id, sender_id, conversation_id, edited_at, deleted, ciphertext',
            )
            .inFilter('id', messageIds)
            .retriedOnce();
        return [
          for (final row in rows)
            BackupLockedRow(
              id: row['id'] as String,
              sender: row['sender_id'] as String,
              chat: row['conversation_id'] as String,
              edited: row['edited_at'] != null,
              deleted: row['deleted'] != null,
              ciphertext: row['ciphertext'] as String?,
            ),
        ];
      });
}

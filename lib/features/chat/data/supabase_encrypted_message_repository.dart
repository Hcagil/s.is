import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../../../data/postgrest_retry.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/message.dart';
import 'chat_rows.dart';

/// [EncryptedMessageRepository] over the messages table and the edit_message_encrypted function.
final class SupabaseEncryptedMessageRepository
    implements EncryptedMessageRepository {
  SupabaseEncryptedMessageRepository(this._client);

  final SupabaseClient _client;

  static const _columns =
      'id, conversation_id, sender_id, body, created_at, reply_to, forwarded, edited_at, attachment_path, ciphertext, olm_type';

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String ciphertext,
    required int olmType,
    String? replyTo,
    bool forwarded = false,
    String? attachmentPath,
    String? earlier,
  }) async {
    final me = _client.auth.currentUser?.id;
    if (me == null) return const Err(DeniedFailure());
    // Where it went is known here: the answer adds only when it was stored.
    Message stored(Map<String, dynamic> row, String sent) => _toMessage({
      ...row,
      'id': id,
      'conversation_id': conversationId,
      'sender_id': me,
      'body': lockedBodyPlaceholder,
      'reply_to': replyTo,
    }, sent: sent);
    try {
      final row = await _client
          .from('messages')
          .insert({
            'id': id,
            'conversation_id': conversationId,
            'sender_id': me,
            'body': lockedBodyPlaceholder,
            'ciphertext': ciphertext,
            'olm_type': olmType,
            'reply_to': ?replyTo,
            if (forwarded) 'forwarded': true,
            'attachment_path': ?attachmentPath,
          })
          .select(_columns)
          .single();
      // An answer that names another chat is asked for again by its id.
      final foreign = foreignAnswer(conversationId, row);
      if (foreign != null) return Err(foreign);
      return Ok(stored(row, ciphertext));
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        // This id is already stored: an earlier attempt reached the server but its answer was lost. Accept it as ours only when the ciphertext is identical, never on trust.
        try {
          final row = await _client
              .from('messages')
              .select(_columns)
              .eq('id', id)
              .maybeSingle()
              .retriedOnce();
          if (row == null) return const Err(DeniedFailure());
          final ours =
              row['sender_id'] == me &&
              row['conversation_id'] == conversationId &&
              (row['ciphertext'] == ciphertext ||
                  (earlier != null && row['ciphertext'] == earlier)) &&
              (replyTo == null || row['reply_to'] == replyTo);
          if (!ours) return const Err(DeniedFailure());
          // Equal to one of the two this phone sent, see above.
          return Ok(stored(row, row['ciphertext'] as String));
        } catch (e2) {
          return Err(_asFailure(e2));
        }
      }
      return Err(_asFailure(e));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Message>> edit({
    required String id,
    required String ciphertext,
    required int olmType,
  }) async {
    try {
      final row = await _client.rpc(
        'edit_message_encrypted',
        params: {'p_id': id, 'p_ciphertext': ciphertext, 'p_olm_type': olmType},
      );
      return Ok(_toMessage(row as Map<String, dynamic>, sent: ciphertext));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  Failure _asFailure(Object e) {
    if (e is PostgrestException && (e.code == '42501' || e.code == 'ENCR1')) {
      return const DeniedFailure();
    }
    return readableFailure(e);
  }

  // [sent] = the ciphertext this phone just stored; its hash is what the backup compares.
  Message _toMessage(Map<String, dynamic> row, {required String sent}) {
    // Exactly one of the two set is a forged row: show it locked, never plain.
    final half = (row['ciphertext'] == null) != (row['olm_type'] == null);
    return Message(
      id: row['id'] as String,
      conversationId: row['conversation_id'] as String,
      senderId: row['sender_id'] as String,
      body: half ? lockedBodyPlaceholder : row['body'] as String,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      attachmentPath: row['attachment_path'] as String?,
      replyTo: row['reply_to'] as String?,
      forwarded: row['forwarded'] as bool? ?? false,
      editedAt: row['edited_at'] == null
          ? null
          : DateTime.parse(row['edited_at'] as String).toLocal(),
      sentHash: sha256.convert(utf8.encode(sent)).toString(),
    );
  }
}

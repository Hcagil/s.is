import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../domain/group_key_server.dart';
import '../domain/key_directory.dart';

/// [GroupKeyServer] over the group key functions of the database.
final class SupabaseGroupKeyServer implements GroupKeyServer {
  SupabaseGroupKeyServer(this._client);

  final SupabaseClient _client;

  Future<Result<T>> _call<T>(
    String name,
    Map<String, Object?> params,
    T Function(Object? answer) read,
  ) async {
    try {
      return Ok(read(await _client.rpc<Object?>(name, params: params)));
    } on PostgrestException catch (e) {
      return Err(switch (e.code) {
        '42501' => const DeniedFailure(),
        'RLMT1' => const SearchLimitFailure(),
        _ => readableFailure(e),
      });
    } catch (e) {
      return Err(readableFailure(e));
    }
  }

  static List<Map<String, dynamic>> _rows(Object? answer) =>
      (answer! as List<dynamic>).cast<Map<String, dynamic>>();

  static ClaimedKeys _keys(Map<String, dynamic> row, {int level = 0}) =>
      ClaimedKeys(
        identityKey: row['identity_key'] as String,
        signingKey: row['signing_key'] as String,
        deviceSignature: row['device_signature'] as String,
        oneTimeKey: '',
        isFallback: false,
        lockLevel: level,
      );

  static List<Map<String, Object>> _shares(List<GroupKeyShare> shares) => [
    for (final s in shares)
      {
        'user_id': s.userId,
        'identity_key': s.identityKey,
        'ciphertext': s.ciphertext,
        'olm_type': s.olmType,
      },
  ];

  @override
  Future<Result<GroupRoster>> roster(String conversationId) =>
      _call('group_key_roster', {'conversation': conversationId}, (answer) {
        final map = answer! as Map<String, dynamic>;
        return GroupRoster(
          lockable: map['lockable'] as bool,
          locked: map['locked'] as bool,
          members: [
            for (final row in _rows(map['members']))
              (
                userId: row['user_id'] as String,
                keys: row['identity_key'] == null
                    ? null
                    : _keys(row, level: (row['lock_level'] as num).toInt()),
              ),
          ],
        );
      });

  @override
  Future<Result<void>> start({
    required String conversationId,
    required String sessionId,
    required String signature,
    required List<GroupKeyShare> shares,
  }) => _call('start_group_session', {
    'conversation': conversationId,
    'session': sessionId,
    'signature': signature,
    'shares': _shares(shares),
  }, (_) {});

  @override
  Future<Result<void>> share(String sessionId, List<GroupKeyShare> shares) =>
      _call('share_group_keys', {
        'session': sessionId,
        'shares': _shares(shares),
      }, (_) {});

  @override
  Future<Result<List<WaitingGroupKey>>> waiting() => _call(
    'my_group_keys',
    const {},
    (answer) => [
      for (final row in _rows(answer))
        WaitingGroupKey(
          sessionId: row['session_id'] as String,
          conversationId: row['conversation_id'] as String,
          senderId: row['sender_id'] as String,
          signingKey: row['signing_key'] as String,
          signature: row['signature'] as String,
          fromUser: row['from_user'] as String,
          ciphertext: row['ciphertext'] as String,
          olmType: (row['olm_type'] as num).toInt(),
        ),
    ],
  );

  @override
  Future<Result<void>> done(List<WaitingGroupKey> keys) =>
      _call('group_keys_done', {
        'done': [
          for (final k in keys)
            {'session_id': k.sessionId, 'from_user': k.fromUser},
        ],
      }, (_) {});

  @override
  Future<Result<void>> want(List<String> sessionIds) =>
      _call('want_group_keys', {'sessions': sessionIds}, (_) {});

  @override
  Future<Result<List<GroupKeyRequest>>> requests() => _call(
    'group_key_requests',
    const {},
    (answer) => [
      for (final row in _rows(answer))
        GroupKeyRequest(
          sessionId: row['session_id'] as String,
          conversationId: row['conversation_id'] as String,
          senderId: row['sender_id'] as String,
          userId: row['user_id'] as String,
          keys: _keys(row),
          first: row['first'] as String,
        ),
    ],
  );
}

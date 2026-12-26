import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../../../data/postgrest_retry.dart';
import '../../../data/realtime_channels.dart';
import '../domain/locked_vote_repository.dart';

/// [LockedVoteRepository] over locked_poll_votes and set_poll_vote_encrypted. Row-level security decides what is returned.
final class SupabaseLockedVoteRepository implements LockedVoteRepository {
  SupabaseLockedVoteRepository(this._client);

  final SupabaseClient _client;

  static const _columns =
      'message_id, user_id, conversation_id, ciphertext, olm_type, updated_at';

  Failure _asFailure(Object e) => switch (e) {
    PostgrestException(:final code) when code == '42501' =>
      const DeniedFailure(),
    _ => readableFailure(e),
  };

  static LockedVote _row(Map<String, dynamic> r) => LockedVote(
    messageId: r['message_id'] as String,
    userId: r['user_id'] as String,
    conversationId: r['conversation_id'] as String,
    ciphertext: r['ciphertext'] as String,
    olmType: (r['olm_type'] as num).toInt(),
    updatedAt: DateTime.parse(r['updated_at'] as String),
  );

  @override
  Future<Result<List<LockedVote>>> votes(String conversationId) async {
    try {
      final rows = await _client
          .from('locked_poll_votes')
          .select(_columns)
          .eq('conversation_id', conversationId)
          .order('updated_at', ascending: false)
          .limit(1000)
          .retriedOnce();
      return Ok([for (final r in rows.reversed) _row(r)]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<List<LockedVote>>> changedSince(
    DateTime? from, {
    required int limit,
  }) async {
    try {
      final since = from ?? DateTime.fromMillisecondsSinceEpoch(0);
      final rows = await _client
          .from('locked_poll_votes')
          .select(_columns)
          .gte('updated_at', since.toUtc().toIso8601String())
          .order('updated_at', ascending: true)
          .limit(limit)
          .retriedOnce();
      return Ok([for (final r in rows) _row(r)]);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<void>> cast(
    String messageId,
    String ciphertext,
    int olmType,
  ) async {
    try {
      await _client.rpc(
        'set_poll_vote_encrypted',
        params: {
          'message': messageId,
          'ciphertext': ciphertext,
          'olm_type': olmType,
        },
      );
      return const Ok(null);
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<Stream<LockedVote>>> updates(String conversationId) async {
    // postgres_changes, never broadcast: a broadcast skips RLS.
    final channel = _client.channel('locked-votes:$conversationId');
    final controller = StreamController<LockedVote>();
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'locked_poll_votes',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'conversation_id',
        value: conversationId,
      ),
      callback: (payload) {
        if (controller.isClosed) return;
        final row = payload.newRecord;
        // An event the server could not authorise carries no row.
        if (row['message_id'] == null) return;
        controller.add(_row(row));
      },
    );
    controller.onCancel = () => leaveChannel(_client, channel);
    try {
      await joinChannel(channel);
    } catch (e) {
      leaveChannel(_client, channel, controller);
      return Err(_asFailure(e));
    }
    return Ok(controller.stream);
  }
}

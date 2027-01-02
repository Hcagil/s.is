import '../../../core/failure.dart';

/// One member's locked ballot as the server holds it.
final class LockedVote {
  const LockedVote({
    required this.messageId,
    required this.userId,
    required this.conversationId,
    required this.ciphertext,
    required this.olmType,
    required this.updatedAt,
  });

  final String messageId;
  final String userId;
  final String conversationId;

  /// Base64 Olm message.
  final String ciphertext;

  /// 0 pre-key, 1 normal.
  final int olmType;

  /// Server time of the last change.
  final DateTime updatedAt;
}

/// The server side of locked polls: it stores and hands out ciphertext, one row per member and message. Never throws.
abstract interface class LockedVoteRepository {
  /// Every row of [conversationId] the caller may read, oldest first.
  Future<Result<List<LockedVote>>> votes(String conversationId);

  /// Rows of all the caller's chats changed at or after [from] (all when null), oldest first, at most [limit].
  Future<Result<List<LockedVote>>> changedSince(
    DateTime? from, {
    required int limit,
  });

  /// Replaces the caller's row on the locked message [messageId]. The same bytes again are harmless.
  Future<Result<void>> cast(String messageId, String ciphertext, int olmType);

  /// Rows of [conversationId] as they change; resolves once subscribed.
  Future<Result<Stream<LockedVote>>> updates(String conversationId);
}

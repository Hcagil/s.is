import 'poll_ballot.dart';

/// The ballots of locked polls kept on the phone (encrypted at rest): a peer's ballot can be opened only once and the member's own never, so this is the only readable copy. A row is told apart by sealed, the sha256 hex of its ciphertext. Reads never throw (empty/null on failure); a write that fails throws.
abstract interface class BallotStore {
  /// The ballots that count in [conversationId], by message then member.
  Future<Map<String, Map<String, PollBallot>>> ofChat(String conversationId);

  /// The ballots that count on [messageId], by member.
  Future<Map<String, PollBallot>> ofMessage(String messageId);

  /// The highest seq kept for this member and poll, tries included; 0 when none.
  Future<int> lastSeq(String messageId, String userId);

  /// Whether exactly this ballot counts here already.
  Future<bool> has(String messageId, String userId, String sealed);

  /// Keeps [ballot]. It counts at once and replaces the member's older one, unless a newer one or a closing one is already there. With [tried] it only waits for [accept]: the member's own ballot, kept before the server has it.
  Future<void> put(
    PollBallot ballot, {
    required String conversationId,
    required String sealed,
    bool tried = false,
  });

  /// The server holds the member's own tried ballot [sealed]: it counts now and replaces the older ones. False when nothing changed.
  Future<bool> accept(String messageId, String userId, String sealed);

  /// Forgets a tried ballot the server refused.
  Future<void> drop(String messageId, String userId, String sealed);

  /// Server time up to which every ballot was taken in; null at first.
  Future<DateTime?> takenUntil();
  Future<void> saveTakenUntil(DateTime at);
}

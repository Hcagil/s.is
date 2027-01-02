import '../../../core/failure.dart';

/// The two keys of a contact's phone that were compared by a person and marked "matches" on THIS phone.
final class VerifiedKeys {
  const VerifiedKeys({required this.curve25519, required this.ed25519});
  final String curve25519;
  final String ed25519;

  @override
  bool operator ==(Object other) =>
      other is VerifiedKeys &&
      other.curve25519 == curve25519 &&
      other.ed25519 == ed25519;

  @override
  int get hashCode => Object.hash(curve25519, ed25519);
}

/// The last time a contact's key changed on this phone (a new session for a new identity key).
final class KeyChange {
  const KeyChange({required this.at, required this.wasVerified});

  /// When this phone saw the change.
  final DateTime at;

  /// The contact was marked verified before the change.
  final bool wasVerified;
}

/// This phone's own two public keys.
final class OwnKeys {
  const OwnKeys({required this.curve25519, required this.ed25519});
  final String curve25519;
  final String ed25519;
}

/// What this phone remembers for security codes. Everything stays on the phone.
abstract interface class SecurityCodeStore {
  /// This phone's own identity (Curve25519) and signing (Ed25519) keys; null when no account is stored.
  Future<OwnKeys?> ownKeys();

  /// The identity key of the newest-used stored session with [peerUserId]; null when there is none. This is the only key the peer half of a code may come from.
  Future<String?> sessionPeerKey(String peerUserId);

  /// The keys marked as verified for [peerUserId], or null.
  Future<VerifiedKeys?> verified(String peerUserId);

  /// Remembers [keys] as verified for [peerUserId] (replaces an older mark).
  Future<void> markVerified(String peerUserId, VerifiedKeys keys);

  /// Removes the verified mark of [peerUserId].
  Future<void> clearVerified(String peerUserId);

  /// The last key change seen for [peerUserId], or null.
  Future<KeyChange?> keyChange(String peerUserId);
}

/// Where [CipherChatMemory] keeps since when a group is locked: such a chat takes nothing readable of any kind, and stays a group.
String groupHeldSlot(String conversationId) => 'every:$conversationId';

/// Where [CipherChatMemory] keeps since when the other phone of a private chat locks every kind: nothing readable written after that is from it.
String kindsHeldSlot(String conversationId) => 'kinds:$conversationId';

/// Where [CipherChatMemory] keeps how far this phone had read [conversationId] when its first locked message came: what was said between the two was said before the locking, however late it arrives.
String readUpToSlot(String conversationId) => 'upto:$conversationId';

/// The time of a mark made before the server's time is known: by this phone's own locked send, or by a notification. Never the phone's clock, which must not decide what is shown; the first locked message read from the server brings it down to the real one.
final heldTimeUnknown = DateTime.utc(9999);

/// Remembers per chat that it has held a locked (encrypted) text.
abstract interface class CipherChatMemory {
  /// When the first locked text of [conversationId] was created (earliest one remembered); null when the chat never held one.
  Future<DateTime?> heldSince(String conversationId);

  /// Remembers a locked text created at [at] in [conversationId]; keeps the earlier time if one is already stored.
  Future<void> markHeld(String conversationId, DateTime at);
}

/// Remembers who a private chat is with: the server's list may not put somebody else in their place.
abstract interface class ChatPartnerMemory {
  /// False when [conversationId] is known to be with someone other than [userId]. [remember] keeps [userId] when nobody is known yet. Err when it cannot be read.
  Future<Result<bool>> isWith(
    String conversationId,
    String userId, {
    bool remember = false,
  });
}

/// What the phone checks before a text leaves it. Every answer is an Err when the store cannot be read: the caller then sends nothing.
abstract interface class SendGuardStore {
  /// True when this phone has ever locked or opened a text with [peerUserId], marked them verified, or seen a locked text in [conversationId]: such a chat never takes a readable text again.
  Future<Result<bool>> everLocked(String peerUserId, String conversationId);

  /// True when a text may be locked for [current], the peer's keys in the directory now. False when the peer was verified for other keys and the member has not decided yet: the change is then recorded, the verified mark removed and the peer kept waiting until [acceptNewKeys] or [SecurityCodeStore.markVerified].
  Future<Result<bool>> mayLockFor(String peerUserId, VerifiedKeys current);

  /// True while texts to [peerUserId] wait for the member's decision about new keys.
  Future<bool> waitsForDecision(String peerUserId);

  /// The member sends to the new keys without comparing the code.
  Future<void> acceptNewKeys(String peerUserId);
}

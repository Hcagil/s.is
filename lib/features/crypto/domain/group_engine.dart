import '../../../core/failure.dart';
import 'session_engine.dart';

/// The Olm type of a locked group message: its ciphertext is `<session id>:<base64 of the Megolm message>`.
const int groupOlmType = 2;

/// The session a locked group message names; null when [ciphertext] is not one.
String? groupSessionOf(String ciphertext) {
  final at = ciphertext.indexOf(':');
  return at < 0 ? null : ciphertext.substring(0, at);
}

/// The text a phone signs to say that a group session is its own. Both phones must build it the same way.
String groupSessionStatement(
  String userId,
  String conversationId,
  String sessionId,
) => 'sis-group-v1|$userId|$conversationId|$sessionId';

/// This phone's sending session of one group.
final class GroupSending {
  const GroupSending({
    required this.sessionId,
    required this.signature,
    required this.madeAt,
    required this.sent,
    required this.handed,
    required this.announced,
  });

  final String sessionId;

  /// Of [groupSessionStatement], by this phone's signing key.
  final String signature;
  final DateTime madeAt;

  /// How many messages it has locked.
  final int sent;

  /// Who holds its key: member id to the identity key of the phone it was handed to.
  final Map<String, String> handed;

  /// The server knows it; nothing is locked with it before.
  final bool announced;
}

/// The key of one group session as it travels between two phones.
final class GroupKey {
  const GroupKey({
    required this.sessionId,
    required this.conversationId,
    required this.senderId,
    required this.signingKey,
    required this.signature,
    required this.key,
  });

  final String sessionId;
  final String conversationId;

  /// Who made the session, and only whose messages it opens.
  final String senderId;

  /// The maker's signing key, and what it signed: [groupSessionStatement].
  final String signingKey;
  final String signature;
  final String key;
}

/// The group sessions on this phone. Every change is one transaction of the encrypted on-phone store.
abstract interface class GroupEngine {
  /// This phone's sending session of [conversationId]; Ok(null) when it has none.
  Future<Result<GroupSending?>> sending(String conversationId);

  /// Makes a new one for [me], in place of any older; it is not [GroupSending.announced] yet.
  Future<Result<GroupSending>> start(String conversationId, String me);

  /// Remembers that the server has [sessionId] and that its key went to [phones] (member id to identity key).
  Future<Result<void>> handedOut(String sessionId, Map<String, String> phones);

  /// Locks [plaintext] with the sending session [sessionId] of [conversationId]. The session and, with [queue], the send_queue row are written in ONE transaction before this returns. Err(SessionPendingFailure) when that is no longer the announced session.
  Future<Result<LockedText>> lock(
    String conversationId,
    String sessionId,
    String plaintext, {
    QueueTarget? queue,
  });

  /// The key that opens [sessionId]'s messages from [fromMessage] (a locked message of it) on, or from its next own message when null. Ok(null) when this phone cannot open that message itself.
  Future<Result<String?>> keyFrom(String sessionId, String? fromMessage);

  /// Whose phones this phone's own session [sessionId] was handed to; null when it is not its own.
  Future<Map<String, String>?> handedTo(String sessionId);

  /// Stores a received key; one that reaches further back wins over the one held. Err(UnreadableMessageFailure) when the signature, the key and the session id do not belong together, or the session is held for another group or member.
  Future<Result<void>> keep(GroupKey key);

  /// Whose session this is, of which group, and the key it is signed with; null when it is not held.
  Future<({String senderId, String conversationId, String signingKey})?>
  makerOf(String sessionId);

  /// Opens a message of [senderId] in [conversationId]; the same message opens as often as asked. Err(SessionPendingFailure): its key is not here, or starts after this message. Err(UnreadableMessageFailure): it is not theirs, not of this group, or changed on the way. [save] is awaited in the same transaction.
  Future<Result<String>> open({
    required String conversationId,
    required String senderId,
    required String ciphertext,
    PlaintextSave? save,
  });
}

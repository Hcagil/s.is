import '../../../core/failure.dart';
import 'message.dart';

/// The body every locked message row holds (the server CHECK requires exactly this text); the real text is only in the ciphertext.
const String lockedBodyPlaceholder = '🔒 Encrypted message';

/// [Message.sealed] of a placeholder shown while the store could not say whether a plain text may be shown: not a finished result, it is judged again. Stored like this it means "not known where it arrived": shut in a private chat.
const notKnownSeal = '?';

/// The same for a text that had just arrived, which stays doubted.
const notKnownFreshSeal = '?fresh';

/// What the store writes over [notKnownSeal] when, at the moment the row was first written, it lay outside the range of the chat the phone already held: only such a row may later be trusted by its date.
const notKnownOutsideSeal = '?outside';

/// Whether a stored placeholder still waits for its answer (it holds no text).
bool isNotKnownSeal(String? seal) =>
    seal == notKnownSeal ||
    seal == notKnownFreshSeal ||
    seal == notKnownOutsideSeal;

/// A store that reads one row and the held range of its chat together, and says when that read did not run. Separate from MessageStore so existing fakes keep working.
abstract interface class RowRangeStore {
  /// The stored row [id] (null: none) and the oldest time of the unbroken range held for the chat (null: none), read in one transaction. Null as a whole when the read did not run (closed, damaged, busy or any fault). Never throws.
  Future<({Message? row, DateTime? from, DateTime? to})?> rowAndRange(
    String conversationId,
    String id,
  );
}

/// Whether [body] is only the stand-in text of a locked message (never the real text): such a body is never forwarded or re-sent.
bool isLockedPlaceholder(String body) => body == lockedBodyPlaceholder;

/// Stores and edits locked (Olm-encrypted) text messages. The caller locks the text first; this only moves the ciphertext to the server.
abstract interface class EncryptedMessageRepository {
  /// Inserts the locked message [id] into [conversationId] as the signed-in member: body = [lockedBodyPlaceholder], [ciphertext] (base64) and [olmType] (0 pre-key, 1 normal). Returns the stored row (its body is the placeholder; the caller keeps its own plaintext). [replyTo] answers a message of that chat; [forwarded] marks a forward. [attachmentPath] is where the message's locked file lies (path only, no key); it is in the returned row. A retried call with the same [id] after a lost answer reads the stored row back as Ok only when it is ours: same sender, same conversation and the SAME ciphertext (and reply target when given); any other row with that id is Err(DeniedFailure). Err(DeniedFailure) when the server refuses (not a member, a member without live keys, a bot or group chat); a retryable NetworkFailure when offline.
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String ciphertext,
    required int olmType,
    String? replyTo,
    bool forwarded = false,
    String? attachmentPath,
    String? earlier,
  });

  /// Replaces the ciphertext of the member's own locked message [id] with a fresh one (RPC edit_message_encrypted). Returns the updated row (body still the placeholder, editedAt set). Err(DeniedFailure) when the server refuses: not theirs, not a locked row, deleted, forwarded, older than 6 hours, or a member has no live keys.
  Future<Result<Message>> edit({
    required String id,
    required String ciphertext,
    required int olmType,
  });
}

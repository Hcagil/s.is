import 'message.dart';

/// One chat's unsent text and reply target, as kept on the phone.
final class StoredDraft {
  const StoredDraft({this.text = '', this.replyTo});
  final String text;
  final Message? replyTo;
}

/// Where unsent text is kept on the phone, one row per account and chat.
abstract interface class DraftStore {
  /// What is kept for [conversationId] of [userId], or null. A replied-to message that is deleted or no longer stored is left out. Throws when the read fails.
  Future<StoredDraft?> load(String userId, String conversationId);

  /// Replaces the chat's row; empty [text] with no [replyTo] (a message id) removes it. Throws StoreWriteException when the write fails.
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyTo,
  );
}

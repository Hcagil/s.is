import 'package:sis/features/chat/domain/message_store.dart';

/// What a page asked just before this call would pass as `asked`.
extension HeldIds on MessageStore {
  Future<Set<String>> heldIds(String conversationId) =>
      messageIds(conversationId);
}

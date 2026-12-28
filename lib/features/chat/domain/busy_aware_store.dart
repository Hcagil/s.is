import 'conversation.dart';
import 'message.dart';

/// ChatListWithPushStore.loadWithPush that tells "busy" from "nothing saved".
abstract interface class BusyAwareSnapshotStore {
  /// Null when the store stayed busy through its retries; `saved` is null when there is nothing usable. Never throws.
  Future<({({List<Conversation> list, List<Message> push})? saved})?>
  loadUnlessBusy(String ownerId);
}

/// Lets a caller tell "the store is busy just now" from "nothing stored".
/// Separate from MessageStore so existing fakes of MessageStore keep working.
abstract interface class BusyAwareStore {
  /// [MessageStore.newest], but null when the store stayed busy through its retries,
  /// so it has not said what it holds. Every other failure answers empty, as there.
  /// Never throws.
  Future<List<Message>?> newestUnlessBusy(
    String conversationId, {
    int limit = 50,
  });
}

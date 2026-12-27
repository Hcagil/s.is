import 'message.dart';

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

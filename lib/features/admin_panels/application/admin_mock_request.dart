import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A tap on a mock message in Talk asks the panels screen to open this file entry's mock over the chat.
final adminMockRequestProvider = NotifierProvider<AdminMockRequest, String?>(
  AdminMockRequest.new,
);

class AdminMockRequest extends Notifier<String?> {
  @override
  String? build() => null;

  /// Asks for the mock of file entry [entryId] to be opened.
  void request(String entryId) => state = entryId;

  /// The panels screen took the request.
  void clear() => state = null;
}

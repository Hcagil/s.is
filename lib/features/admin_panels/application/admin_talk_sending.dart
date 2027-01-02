import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../domain/admin_mock_about.dart';
import 'admin_drafts.dart';
import 'admin_panels_controller.dart';

/// Draft keys whose talk text is on its way: one send per conversation, however often the box is built.
final adminTalkSendingProvider =
    NotifierProvider<AdminTalkSending, Set<String>>(AdminTalkSending.new);

class AdminTalkSending extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// Null when a send of this conversation is already running, else its outcome.
  Future<({Failure? failure})?> send(
    String text, {
    String? conv,
    AdminMockAbout? about,
  }) async {
    final key = adminTalkDraftKey(conv);
    if (state.contains(key)) return null;
    final drafts = ref.read(adminDraftsProvider);
    state = {...state, key};
    try {
      final f = adminUnshown(
        await ref
            .read(adminPanelsProvider.notifier)
            .sendTalk(text, conv: conv, about: about),
      );
      // Removed here, not in the box: it may be gone by now. Text typed since then stays.
      if (f == null) await drafts.remove(key, ifText: text);
      return (failure: f);
    } finally {
      if (ref.mounted) state = {...state}..remove(key);
    }
  }
}

/// The owner's presses on Send: how many, and in which conversation the last
/// one was. Only a press takes the message list to its end.
final adminSendPressProvider =
    NotifierProvider<AdminSendPress, ({int count, String? conv})>(
      AdminSendPress.new,
    );

class AdminSendPress extends Notifier<({int count, String? conv})> {
  @override
  ({int count, String? conv}) build() => (count: 0, conv: null);

  void press(String? conv) => state = (count: state.count + 1, conv: conv);
}

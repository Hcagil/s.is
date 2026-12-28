part of 'chat_controllers.dart';

/// The conversation the message screen is showing, or null on the list screen.
///
/// [MessagesController] watches this, so opening a conversation rebuilds it and
/// closing one tears the Realtime subscription down. A family provider would
/// keep a controller per conversation alive; only one is ever on screen.
final openConversationProvider = NotifierProvider<OpenConversation, String?>(
  OpenConversation.new,
);

class OpenConversation extends Notifier<String?> {
  @override
  String? build() {
    // A new account starts with nothing open.
    ref.watch(currentUserIdProvider);
    return null;
  }

  void open(String conversationId) => state = conversationId;

  void close() => state = null;
}

/// The chats whose reader stands above the newest message. The one truth for "what arrives there is not seen": the list counts it and nothing marks it read until the reader is at the newest or opens the chat again.
final readingUpProvider = NotifierProvider<ReadingUp, Set<String>>(
  ReadingUp.new,
);

class ReadingUp extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.watch(currentUserIdProvider);
    return const {};
  }

  void add(String id) => state = {...state, id};

  void remove(String id) => state = {...state}..remove(id);
}

/// Whether the app is on screen. False from AppLifecycleListener.onHide to
/// onShow (wired in app/sis_app.dart): a message that arrives meanwhile is
/// not marked read -- nobody saw it -- the resume catch-up
/// (resumeCatchUpProvider) marks it when the member returns.
final appVisibleProvider = NotifierProvider<AppVisible, bool>(AppVisible.new);

class AppVisible extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool visible) => state = visible;
}

/// Called when the app comes back to the foreground: the open chat and the
/// chat list fetch what they missed, and the open chat's notification goes
/// (its messages are on screen).
///
/// Those messages are also marked read: this phone's own Realtime listener
/// never heard what arrived while it was backgrounded (iOS suspends the
/// socket at once), so nothing else would tell the sender. The read marks
/// are joined again and re-read too, for the opposite case: a read that
/// happened while THIS phone was backgrounded.
final resumeCatchUpProvider = Provider<void Function()>((ref) {
  return () {
    // Nothing to catch up on before sign-in (and no repository to ask).
    if (ref.read(sessionControllerProvider).value is! Allowed) return;
    // The phone's own message store catches up on what changed meanwhile.
    unawaited(ref.read(storeSyncProvider).run());
    final open = ref.read(openConversationProvider);
    final list = ref.read(conversationListProvider.notifier);
    if (open == null) {
      unawaited(list.catchUp());
      return;
    }
    ref.read(messagesProvider.notifier).catchUp();
    unawaited(ref.read(pushSourceProvider).clearConversation(open));
    ref.invalidate(readMarksProvider);
    // A reader further up has not seen what came: not marked, only re-read.
    if (ref.read(readingUpProvider).contains(open)) {
      unawaited(list.catchUp());
      return;
    }
    // Marked first, so the list's re-read sees the count already at zero.
    unawaited(list.markRead(open).then((_) => list.catchUp()));
  };
});

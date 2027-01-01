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
  int _last = 0;
  int _current = 0; // the opening [state] belongs to
  bool _gone = false; // that opening's screen has been popped

  /// The chat whose screen is still there, with its opening; null otherwise.
  ({String id, int opening})? get onScreen {
    final id = state;
    return id == null || _gone ? null : (id: id, opening: _current);
  }

  @override
  String? build() {
    // A new account starts with nothing open.
    ref.watch(currentUserIdProvider);
    return null;
  }

  /// Returns the number of this opening.
  int open(String conversationId) {
    _gone = false;
    _current = ++_last;
    state = conversationId;
    return _current;
  }

  void close() => state = null;

  /// The screen of [opening] has been popped.
  void left(int opening) {
    if (opening == _current) _gone = true;
  }

  /// Whether nothing was opened or closed since [opening].
  bool isCurrent(int opening) => state != null && opening == _current;

  /// Hands the screen back to the chat underneath, as its own earlier opening.
  void handBack(({String id, int opening}) under) {
    _gone = false;
    _current = under.opening;
    state = under.id;
  }

  /// Closes, but only for [opening].
  void closeOpening(int opening) {
    if (isCurrent(opening)) close();
  }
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

/// The one answer to "does the member see the newest message of chat [id] now". Every road that marks a chat read, or counts a new message, asks it.
bool chatSeen(Ref ref, String id) =>
    !ref.read(chatCoveredProvider) && _seenUncovered(ref, id);

// Apart, because ChatCovered may not read its own provider.
bool _seenUncovered(Ref ref, String id) =>
    ref.read(openConversationProvider.notifier).onScreen?.id == id &&
    !ref.read(readingUpProvider).contains(id) &&
    ref.read(appVisibleProvider) &&
    ref.read(settlingChatProvider) != id;

/// True while a full page covers the chat (set by the app's route stack); a sheet or dialog leaves it visible. Uncovered again, what is then on screen is read.
final chatCoveredProvider = NotifierProvider<ChatCovered, bool>(
  ChatCovered.new,
);

class ChatCovered extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool covered) {
    if (state == covered) return;
    state = covered;
    final open = ref.read(openConversationProvider);
    if (!covered && open != null && _seenUncovered(ref, open)) {
      unawaited(ref.read(conversationListProvider.notifier).markRead(open));
    }
  }
}

/// The chat left on screen by a return to the app, held back for a moment: a notification tap arrives just after, and what it leaves behind was not seen.
final settlingChatProvider = NotifierProvider<SettlingChat, String?>(
  SettlingChat.new,
);

class SettlingChat extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? id) => state = id;
}

/// True while that moment runs.
final resumeSettlingProvider = Provider<bool>(
  (ref) => ref.watch(settlingChatProvider) != null,
);

// shortcut: a tap that reaches Dart later than this still marks the chat left behind; raise it if a phone shows that.
const _resumeSettle = Duration(milliseconds: 500);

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
  Timer? settle;
  ref.onDispose(() => settle?.cancel());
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
    // A reader further up, or one who has left, has not seen what came: not
    // marked, only re-read.
    if (ref.read(openConversationProvider.notifier).onScreen?.id != open ||
        ref.read(readingUpProvider).contains(open)) {
      unawaited(list.catchUp());
      return;
    }
    // Marked only after a moment, if still seen then (see settlingChatProvider).
    final settling = ref.read(settlingChatProvider.notifier)..set(open);
    settle?.cancel();
    settle = Timer(_resumeSettle, () {
      settling.set(null);
      if (!chatSeen(ref, open)) {
        unawaited(list.catchUp());
        return;
      }
      // Marked first, so the list's re-read sees the count already at zero.
      unawaited(list.markRead(open).then((_) => list.catchUp()));
    });
  };
});

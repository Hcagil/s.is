part of 'chat_controllers.dart';

final behindProvider = NotifierProvider<Behind, Set<String>>(Behind.new);

/// What the server was last asked for and did not give ('list', 'live', 'chat', 'sync', 'read'); empty when the phone is up to date.
class Behind extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.watch(currentUserIdProvider);
    return const {};
  }

  void report(String what, {required bool ok}) {
    if (ok != state.contains(what)) return;
    state = ok ? ({...state}..remove(what)) : {...state, what};
  }
}

/// Seconds between asks while behind; the last one repeats.
const _pauses = [5, 10, 15];

/// Fetches what Realtime missed, the moment something says it was missed:
/// a Realtime channel that re-joined after a dropped connection (the phone's
/// store, the open chat and the chat list read again), and a push that
/// arrives while the app is open (that chat's newest rows are read once).
/// Rows are merged by id, so a row Realtime also delivers is never doubled.
/// While behind it asks again (5, 10, then every 15 s), only while the
/// app is in front.
/// Watched once from the app shell (app/sis_app.dart).
final liveCatchUpProvider = Provider<void>((ref) {
  void others() {
    unawaited(ref.read(storeSyncProvider).run());
    if (ref.read(openConversationProvider) != null) {
      ref.read(messagesProvider.notifier).verifyNewest(force: true);
    }
  }

  void everything() {
    if (ref.read(sessionControllerProvider).value is! Allowed) return;
    others();
    if (ref.exists(conversationListProvider)) {
      unawaited(
        ref.read(conversationListProvider.notifier).reloadQuietly().then((_) {
          // A mark that failed goes again once the list is through.
          if (ref.mounted && ref.read(openConversationProvider) != null) {
            unawaited(ref.read(messagesProvider.notifier).markAgain());
          }
        }),
      );
    }
  }

  void forChat(String conversationId) {
    if (ref.read(sessionControllerProvider).value is! Allowed) return;
    if (ref.read(openConversationProvider) == conversationId) {
      ref.read(messagesProvider.notifier).verifyNewest(force: true);
    } else {
      // The change feed brings that chat's new rows to the phone; the list shows them.
      unawaited(ref.read(storeSyncProvider).run());
    }
    if (ref.exists(conversationListProvider)) {
      unawaited(ref.read(conversationListProvider.notifier).reloadQuietly());
    }
  }

  Timer? timer;
  var tries = 0;
  var asking = false;
  void plan() {
    if (ref.read(behindProvider).isEmpty) {
      timer?.cancel();
      timer = null;
      tries = 0;
      return;
    }
    if (asking || timer != null || !ref.read(appVisibleProvider)) return;
    final seconds = tries < _pauses.length ? _pauses[tries] : _pauses.last;
    timer = Timer(Duration(seconds: seconds), () async {
      timer = null;
      asking = true;
      tries++;
      try {
        if (ref.read(sessionControllerProvider).value is! Allowed) return;
        final behind = ref.read(behindProvider);
        if ((behind.contains('list') || behind.contains('live')) &&
            ref.exists(conversationListProvider)) {
          await ref.read(conversationListProvider.notifier).askAgain();
        }
        if (!ref.mounted) return;
        // Only what is still behind; while the list cannot be read, nothing else is tried.
        final left = ref.read(behindProvider);
        if (left.contains('list')) return;
        if (left.contains('sync')) {
          unawaited(ref.read(storeSyncProvider).run());
        }
        if (left.contains('chat')) {
          ref.read(messagesProvider.notifier).verifyNewest(force: true);
        }
        if (left.contains('read')) {
          await ref.read(messagesProvider.notifier).markAgain();
        }
      } finally {
        asking = false;
        if (ref.mounted) plan();
      }
    });
  }

  ref.listen(behindProvider, (_, _) => plan());
  // The mark belongs to the chat that was open; a chat opened now reads itself.
  ref.listen(openConversationProvider, (_, _) {
    ref.read(behindProvider.notifier)
      ..report('chat', ok: true)
      ..report('read', ok: true);
  });
  ref.listen(appVisibleProvider, (_, visible) {
    timer?.cancel();
    timer = null;
    if (visible) {
      tries = 0;
      plan();
    }
  });
  plan();

  final rejoin = ref
      .watch(realtimeRejoinedProvider)
      .listen((_) => everything());
  final push = ref.watch(foregroundPushProvider).listen(forChat);
  ref.onDispose(() {
    timer?.cancel();
    unawaited(rejoin.cancel());
    unawaited(push.cancel());
  });
});

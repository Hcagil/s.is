import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../domain/conversation.dart';
import 'chat_controllers.dart';
import 'chat_drafts.dart';
import 'chat_selection_controller.dart';
import 'group_controller.dart';

/// Which text the undo bar shows.
enum ChatDeleteNotice { chat, chats, groupLeft }

/// What the undo bar shows. A null [notice] means no bar.
class ChatDeleteState {
  const ChatDeleteState({this.notice, this.secondsLeft = 0, this.failure});

  final ChatDeleteNotice? notice;
  final int secondsLeft;

  /// A refusal waiting to be shown once (see [ChatDelete.consumeFailure]).
  final Failure? failure;
}

final chatDeleteProvider = NotifierProvider<ChatDelete, ChatDeleteState>(
  ChatDelete.new,
);

final class _Job {
  const _Job(this.chats);

  final List<Conversation> chats;
}

/// Deleting chats from the list. The rows leave the list at once; nothing
/// reaches the server until the undo bar runs out (5 s) or another delete
/// starts, so Undo costs nothing and is never wrong.
class ChatDelete extends Notifier<ChatDeleteState> {
  _Job? _pending;
  Timer? _timer;

  @override
  ChatDeleteState build() {
    ref.watch(currentUserIdProvider);
    ref.onDispose(() => _timer?.cancel());
    _pending = null;
    return const ChatDeleteState();
  }

  /// Takes [chats] off the list and starts the undo countdown. A delete
  /// still waiting is committed first. A 1:1 is deleted for the caller only; a
  /// group is only left.
  void start(List<Conversation> chats) {
    if (chats.isEmpty) return;
    if (_pending != null) unawaited(_commit());
    _pending = _Job(chats);
    ref.read(chatSelectionProvider.notifier).clear();
    ref.read(conversationListProvider.notifier).hideLocally([
      for (final c in chats) c.id,
    ]);
    final notice = chats.length > 1
        ? ChatDeleteNotice.chats
        : !chats.single.isGroup
        ? ChatDeleteNotice.chat
        : ChatDeleteNotice.groupLeft;
    state = ChatDeleteState(notice: notice, secondsLeft: 5);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!ref.mounted) {
        timer.cancel();
        return;
      }
      final left = state.secondsLeft - 1;
      if (left <= 0) {
        unawaited(_commit());
      } else {
        state = ChatDeleteState(notice: state.notice, secondsLeft: left);
      }
    });
  }

  /// Puts the waiting delete's rows back; nothing was sent.
  void undo() {
    final job = _pending;
    if (job == null) return;
    _timer?.cancel();
    _pending = null;
    ref.read(conversationListProvider.notifier).restoreLocally(job.chats);
    state = const ChatDeleteState();
  }

  /// The failure has been shown; keep only the bar.
  void consumeFailure() {
    if (state.failure == null) return;
    state = ChatDeleteState(
      notice: state.notice,
      secondsLeft: state.secondsLeft,
    );
  }

  Future<void> _commit() async {
    final job = _pending;
    if (job == null) return;
    _pending = null;
    _timer?.cancel();
    state = const ChatDeleteState();
    final account = ref.read(currentUserIdProvider);
    Failure? first;
    for (final c in job.chats) {
      final result = await _run(c);
      if (result case Err(:final failure)) first ??= failure;
      if (!ref.mounted || ref.read(currentUserIdProvider) != account) return;
    }
    final list = ref.read(conversationListProvider.notifier)
      ..forget([for (final c in job.chats) c.id]);
    await list.reloadQuietly();
    if (!ref.mounted) return;
    if (first != null) {
      state = ChatDeleteState(
        notice: state.notice,
        secondsLeft: state.secondsLeft,
        failure: first,
      );
    }
  }

  Future<Result<void>> _run(Conversation c) async {
    final repo = ref.read(chatDeleteRepositoryProvider);
    final owner = ref.read(currentUserIdProvider);
    if (c.isGroup && !c.hasLeft) {
      final left = await ref.read(groupControllerProvider).leave(c.id);
      if (left case Err(:final failure)) return Err(failure);
    }
    if (!ref.mounted || ref.read(currentUserIdProvider) != owner) {
      return const Ok(null);
    }
    final hidden = await repo.hideChat(c.id);
    // A deleted chat's unsent text goes with it.
    // An account change during the call clears nothing of the new account.
    if (hidden is Ok &&
        ref.mounted &&
        ref.read(currentUserIdProvider) == owner) {
      ref.read(draftsProvider.notifier).forget(c.id);
      // The server accepted: the phone's copy and this run's memory of the chat go now, not with the next list.
      ref.read(conversationListProvider.notifier).eraseDeleted(c.id);
      if (ref.exists(messagesProvider)) {
        ref.read(messagesProvider.notifier).forgetChat(c.id);
      }
    }
    return hidden;
  }
}

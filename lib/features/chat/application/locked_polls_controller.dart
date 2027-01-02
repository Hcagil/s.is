import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../domain/conversation.dart';
import '../domain/message.dart';
import '../domain/poll.dart';
import '../domain/poll_ballot.dart';
import 'chat_controllers.dart';
import 'locked_votes.dart';

/// The locked polls of one chat, live. What a poll asks is on its message ([Message.lockedPoll]); what was said about it comes from the phone's own store, so it is there offline and after a restart.
final lockedPollsProvider = NotifierProvider.autoDispose
    .family<LockedPollsController, LockedPolls, String>(
      LockedPollsController.new,
    );

class LockedPollsController extends Notifier<LockedPolls> {
  LockedPollsController(this.conversationId);

  final String conversationId;

  /// The member's ballots still on their way, shown as if they had arrived.
  final _shown = <String, PollBallot>{};

  @override
  LockedPolls build() {
    _shown.clear();
    final me = ref.watch(currentUserIdProvider);
    final votes = ref.watch(lockedVotesProvider);
    ref.watch(ballotStoreProvider);
    final changes = votes.changes.listen(_reload);
    ref.onDispose(changes.cancel);
    ref.listen(conversationListProvider, (_, next) {
      final chat = _chatIn(next.value);
      if (chat == null) return;
      final group = chat.title != null, peer = chat.other?.userId;
      if (group != state.group || peer != state.peer) {
        state = state.copyWith(peer: peer, group: group);
      }
    });
    unawaited(_load());
    unawaited(_join(votes));
    final chat = _chatIn(ref.read(conversationListProvider).value);
    return LockedPolls(
      me: me,
      peer: chat?.other?.userId,
      group: chat?.title != null,
    );
  }

  Conversation? _chatIn(List<Conversation>? list) =>
      list?.where((c) => c.id == conversationId).firstOrNull;

  Future<void> _load() async {
    final all = await ref.read(ballotStoreProvider)?.ofChat(conversationId);
    if (all == null || !ref.mounted) return;
    state = state.copyWith(
      ballots: {
        ...all,
        for (final own in _shown.values)
          own.messageId: {...?all[own.messageId], own.userId: own},
      },
    );
  }

  Future<void> _reload(String messageId) async {
    final said = await ref.read(ballotStoreProvider)?.ofMessage(messageId);
    if (said == null || !ref.mounted) return;
    final own = _shown[messageId];
    state = state.copyWith(
      ballots: {
        ...state.ballots,
        messageId: {...said, ?own?.userId: ?own},
      },
    );
  }

  /// Follows the chat live, and reads what changed before the join. A failed join only costs the live part.
  Future<void> _join(LockedVotes votes) async {
    final repository = ref.read(lockedVoteRepositoryProvider);
    if (repository == null) return;
    unawaited(votes.refresh(conversationId));
    final joined = await repository.updates(conversationId);
    if (joined case Ok(:final value)) {
      final sub = value.listen((row) => unawaited(votes.open([row])));
      if (!ref.mounted) {
        unawaited(sub.cancel());
        return;
      }
      ref.onDispose(sub.cancel);
      unawaited(votes.refresh(conversationId));
    }
  }

  /// Sets the member's choice on [message] to exactly the options [chosen] (empty = retract). Shown at once, taken back when it did not reach the server.
  Future<Result<void>> vote(Message message, Set<String> chosen) async {
    final poll = state.of(message);
    if (poll == null) return const Err(DeniedFailure());
    if (poll.closed) return const Err(PollClosedFailure());
    if (poll.mine.length == chosen.length && poll.mine.containsAll(chosen)) {
      return const Ok(null);
    }
    final positions = {
      for (final (i, o) in poll.options.indexed)
        if (chosen.contains(o.id)) i,
    };
    if (positions.length != chosen.length ||
        (!poll.multiple && chosen.length > 1)) {
      return const Err(DeniedFailure());
    }
    return _say(
      message,
      (now) => PollBallot(
        messageId: message.id,
        userId: now.userId,
        seq: now.seq,
        choices: positions,
      ),
      (votes) => votes.cast(message, positions),
    );
  }

  /// Retracts the member's vote.
  Future<Result<void>> retract(Message message) => vote(message, const {});

  /// Closes the member's own poll: shown closed at once, open again when it did not reach the server.
  Future<Result<void>> close(Message message) async {
    final poll = state.of(message);
    final peer = state.peer;
    if (poll == null ||
        (peer == null && !state.group) ||
        message.senderId != state.me) {
      return const Err(DeniedFailure());
    }
    if (poll.closed) return const Ok(null);
    return _say(
      message,
      (now) => PollBallot(
        messageId: message.id,
        userId: now.userId,
        seq: now.seq,
        choices: now.choices,
        closed: true,
        counted: state.ballots[message.id]?[peer]?.choices ?? const {},
        totals: state.group ? state.totalsOf(message) : null,
      ),
      (votes) => votes.close(message, state.group ? null : peer),
    );
  }

  Future<Result<void>> _say(
    Message message,
    PollBallot Function(PollBallot now) show,
    Future<Result<void>> Function(LockedVotes votes) send,
  ) async {
    final me = state.me;
    if (me == null) return const Err(DeniedFailure());
    final said = state.ballots[message.id] ?? const {};
    final shown = _shown[message.id] = show(
      said[me] ?? PollBallot(messageId: message.id, userId: me, seq: 0),
    );
    state = state.copyWith(
      ballots: {
        ...state.ballots,
        message.id: {...said, me: shown},
      },
    );
    final result = await send(ref.read(lockedVotesProvider));
    if (!ref.mounted) return result;
    // A later tap shows its own.
    if (identical(_shown[message.id], shown)) _shown.remove(message.id);
    await _reload(message.id);
    return result;
  }
}

/// What a member may do with a poll, wherever its votes live: on the server for an ordinary one, on the phones for a locked one.
final pollActionsProvider = Provider<PollActions>(PollActions.new);

class PollActions {
  PollActions(this._ref);

  final Ref _ref;

  bool _locked(Message m) => m.lockedPoll != null;

  LockedPollsController _own(Message m) =>
      _ref.read(lockedPollsProvider(m.conversationId).notifier);

  /// The poll of [message] as it stands now; null when it is not loaded.
  Poll? of(Message message) => _locked(message)
      ? _ref.read(lockedPollsProvider(message.conversationId)).of(message)
      : _ref.read(pollsProvider).value?[message.id];

  Future<Result<void>> vote(Message message, Set<String> chosen) =>
      _locked(message)
      ? _own(message).vote(message, chosen)
      : _ref.read(pollsProvider.notifier).vote(message.id, chosen);

  Future<Result<void>> retract(Message message) => _locked(message)
      ? _own(message).retract(message)
      : _ref.read(pollsProvider.notifier).retract(message.id);

  Future<Result<void>> close(Message message) => _locked(message)
      ? _own(message).close(message)
      : _ref.read(pollsProvider.notifier).close(message.id);
}

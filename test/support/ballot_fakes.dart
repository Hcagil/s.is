// Stand-ins for the phone's ballot store and the server side of locked polls,
// written from their interfaces.
import 'dart:async';
import 'dart:convert';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/ballot_store.dart';
import 'package:sis/features/chat/domain/locked_vote_repository.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

class MemoryBallotStore implements BallotStore {
  final rows = <(String, String), PollBallot>{};
  final tried = <String, PollBallot>{};
  DateTime? until;

  @override
  Future<Map<String, Map<String, PollBallot>>> ofChat(String c) async {
    final out = <String, Map<String, PollBallot>>{};
    for (final MapEntry(key: (m, u), :value) in rows.entries) {
      (out[m] ??= {})[u] = value;
    }
    return out;
  }

  @override
  Future<Map<String, PollBallot>> ofMessage(String messageId) async =>
      (await ofChat(''))[messageId] ?? const {};

  @override
  Future<int> lastSeq(String m, String u) async => rows[(m, u)]?.seq ?? 0;

  @override
  Future<bool> has(String m, String u, String sealed) async => false;

  @override
  Future<void> put(
    PollBallot ballot, {
    required String conversationId,
    required String sealed,
    bool tried = false,
  }) async => tried
      ? this.tried[sealed] = ballot
      : rows[(ballot.messageId, ballot.userId)] = ballot;

  @override
  Future<bool> accept(String m, String u, String sealed) async {
    final ballot = tried.remove(sealed);
    if (ballot == null) return false;
    rows[(m, u)] = ballot;
    return true;
  }

  @override
  Future<void> drop(String m, String u, String sealed) async =>
      tried.remove(sealed);

  @override
  Future<DateTime?> takenUntil() async => until;
  @override
  Future<void> saveTakenUntil(DateTime at) async => until = at;
}

/// Takes every ballot, unless [answer] says otherwise; hands out none.
class LockedVoteFake implements LockedVoteRepository {
  final casts = <(String, String, int)>[];
  FutureOr<Result<void>> Function()? answer;

  @override
  Future<Result<void>> cast(String messageId, String ct, int olmType) async {
    casts.add((messageId, ct, olmType));
    return await answer?.call() ?? const Ok(null);
  }

  @override
  Future<Result<List<LockedVote>>> votes(String c) async => const Ok([]);
  @override
  Future<Result<List<LockedVote>>> changedSince(
    DateTime? from, {
    required int limit,
  }) async => const Ok([]);
  @override
  Future<Result<Stream<LockedVote>>> updates(String c) async =>
      const Ok(Stream.empty());
}

/// "Locks" a ballot by encoding it, so a test can read what was meant.
class BallotLocker implements TextLocker {
  final ballots = <PollBallot>[];
  Result<QueuedCiphertext?>? answer;

  @override
  Future<Result<QueuedCiphertext?>> lockBallot({
    required String conversationId,
    required PollBallot ballot,
    GroupKeysStaleFailure? after,
  }) async {
    ballots.add(ballot);
    return answer ??
        Ok(
          QueuedCiphertext(
            base64Encode(utf8.encode(encodePollBallot(ballot))),
            1,
          ),
        );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('only a ballot is locked here');
}

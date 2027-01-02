import 'package:drift/drift.dart';

import '../../domain/ballot_store.dart';
import '../../domain/poll_ballot.dart';
import 'drift_message_store.dart';
import 'store_database.dart';

/// [BallotStore] in the poll_ballots table of the same encrypted database as [DriftMessageStore]; erased with it on sign-out. A ballot goes with its message (triggers in store_database.dart).
final class DriftBallotStore implements BallotStore {
  DriftBallotStore(this._store);

  final DriftMessageStore _store;

  static const _takenKey = 'ballots_taken_until';

  static PollBallot _ballot(StoredPollBallotRow r) => PollBallot(
    messageId: r.messageId,
    userId: r.userId,
    seq: r.seq,
    choices: pollPositions(r.choices),
    closed: r.closed,
    counted: pollPositions(r.counted),
    totals: decodePollTotals(r.totals),
  );

  static Expression<bool> _of(
    $PollBallotsTable t,
    String messageId,
    String userId,
  ) => t.messageId.equals(messageId) & t.userId.equals(userId);

  @override
  Future<Map<String, Map<String, PollBallot>>> ofChat(String conversationId) =>
      _store.run(const {}, (db) async {
        final rows =
            await (db.select(db.pollBallots)..where(
                  (t) =>
                      t.conversationId.equals(conversationId) &
                      t.accepted.equals(true),
                ))
                .get();
        final out = <String, Map<String, PollBallot>>{};
        for (final r in rows) {
          (out[r.messageId] ??= {})[r.userId] = _ballot(r);
        }
        return out;
      });

  @override
  Future<Map<String, PollBallot>> ofMessage(String messageId) =>
      _store.run(const {}, (db) async {
        final rows =
            await (db.select(db.pollBallots)..where(
                  (t) =>
                      t.messageId.equals(messageId) & t.accepted.equals(true),
                ))
                .get();
        return {for (final r in rows) r.userId: _ballot(r)};
      });

  @override
  Future<int> lastSeq(String messageId, String userId) => _store.run(0, (
    db,
  ) async {
    final row =
        await (db.select(db.pollBallots)
              ..where((t) => _of(t, messageId, userId))
              ..orderBy([
                (t) => OrderingTerm(expression: t.seq, mode: OrderingMode.desc),
              ])
              ..limit(1))
            .getSingleOrNull();
    return row?.seq ?? 0;
  });

  @override
  Future<bool> has(String messageId, String userId, String sealed) =>
      _store.run(false, (db) async {
        final row =
            await (db.select(db.pollBallots)..where(
                  (t) =>
                      _of(t, messageId, userId) &
                      t.sealed.equals(sealed) &
                      t.accepted.equals(true),
                ))
                .getSingleOrNull();
        return row != null;
      });

  @override
  Future<void> put(
    PollBallot ballot, {
    required String conversationId,
    required String sealed,
    bool tried = false,
  }) => _store.run<void>(
    null,
    (db) => db.transaction(() async {
      final row = PollBallotsCompanion.insert(
        messageId: ballot.messageId,
        userId: ballot.userId,
        sealed: sealed,
        conversationId: conversationId,
        seq: ballot.seq,
        choices: pollBits(ballot.choices),
        closed: Value(ballot.closed),
        counted: Value(pollBits(ballot.counted)),
        totals: Value(encodePollTotals(ballot.totals)),
        accepted: !tried,
      );
      if (tried) {
        await db.into(db.pollBallots).insert(row);
        return;
      }
      await _count(db, row, ballot.seq);
    }),
    write: true,
  );

  /// Lets [row] count unless a newer or a closing one already does.
  static Future<bool> _count(
    StoreDatabase db,
    PollBallotsCompanion row,
    int seq,
  ) async {
    final messageId = row.messageId.value, userId = row.userId.value;
    final now =
        await (db.select(db.pollBallots)..where(
              (t) => _of(t, messageId, userId) & t.accepted.equals(true),
            ))
            .getSingleOrNull();
    if (now != null && (now.closed || now.seq >= seq)) return false;
    // What came before it is done with; a newer try still waits.
    await (db.delete(db.pollBallots)..where(
          (t) => _of(t, messageId, userId) & t.seq.isSmallerOrEqualValue(seq),
        ))
        .go();
    await db.into(db.pollBallots).insert(row);
    return true;
  }

  @override
  Future<bool> accept(String messageId, String userId, String sealed) =>
      _store.run(
        false,
        (db) => db.transaction(() async {
          final row =
              await (db.select(db.pollBallots)..where(
                    (t) => _of(t, messageId, userId) & t.sealed.equals(sealed),
                  ))
                  .getSingleOrNull();
          if (row == null || row.accepted) return false;
          return _count(
            db,
            row.toCompanion(true).copyWith(accepted: const Value(true)),
            row.seq,
          );
        }),
        write: true,
      );

  @override
  Future<void> drop(String messageId, String userId, String sealed) =>
      _store.run<void>(null, (db) async {
        await (db.delete(db.pollBallots)..where(
              (t) =>
                  _of(t, messageId, userId) &
                  t.sealed.equals(sealed) &
                  t.accepted.equals(false),
            ))
            .go();
      }, write: true);

  @override
  Future<DateTime?> takenUntil() => _store.run(null, (db) async {
    final row = await (db.select(
      db.meta,
    )..where((t) => t.key.equals(_takenKey))).getSingleOrNull();
    final at = row == null ? null : int.tryParse(row.value);
    return at == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(at, isUtc: true);
  });

  @override
  Future<void> saveTakenUntil(DateTime at) =>
      _store.run<void>(null, (db) async {
        await db
            .into(db.meta)
            .insertOnConflictUpdate(
              MetaCompanion.insert(
                key: _takenKey,
                value: '${at.microsecondsSinceEpoch}',
              ),
            );
      }, write: true);
}

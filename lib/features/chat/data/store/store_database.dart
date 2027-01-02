import 'package:drift/drift.dart';

import 'tables.dart';

part 'store_database.g.dart';

/// The on-phone message database (see MessageStore). Schema version 7.
@DriftDatabase(
  tables: [
    Messages,
    Conversations,
    SyncStates,
    Meta,
    ReadMarks,
    OlmSessions,
    SendQueueRows,
    ReactionPlains,
    PushInbox,
    Drafts,
    BackupSent,
    BackupSaved,
    BackupSkipped,
    PollBallots,
  ],
)
class StoreDatabase extends _$StoreDatabase {
  StoreDatabase(super.executor);

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final sql in _ftsStatements) {
        await customStatement(sql);
      }
      for (final sql in [..._pushInboxTriggers, ..._pollBallotTriggers]) {
        await customStatement(sql);
      }
      for (final sql in _backupTriggers) {
        await customStatement(sql);
      }
    },
    onUpgrade: (m, from, to) async {
      // v2 added read_marks (seen ticks offline).
      if (from < 2) await m.createTable(readMarks);
      // v3 added olm_sessions and the send queue (tables only).
      if (from < 3) {
        await m.createTable(olmSessions);
        await m.createTable(sendQueueRows);
      }
      // v4 added reaction_plains (opened locked reactions).
      if (from < 4) await m.createTable(reactionPlains);
      // v5 added push_inbox (a message the notification saved while the app was closed) and the triggers that remove it when the real row lands.
      if (from < 5) {
        await m.createTable(pushInbox);
        for (final sql in _pushInboxTriggers) {
          await customStatement(sql);
        }
      }
      // v6 added drafts (the unsent text and reply target of one chat of one account).
      if (from < 6) await m.createTable(drafts);
      // v7 added backup_sent and backup_saved (message backup) and the trigger that empties them.
      if (from < 7) {
        await m.createTable(backupSent);
        await m.createTable(backupSaved);
        await m.createTable(backupSkipped);
        for (final sql in _backupTriggers) {
          await customStatement(sql);
        }
      }
      // v8 added poll_ballots (what each member said about a locked poll) and the triggers that remove it with its message.
      if (from < 8) {
        await m.createTable(pollBallots);
        for (final sql in _pollBallotTriggers) {
          await customStatement(sql);
        }
        // And push_inbox.content (an opened photo, file, place...) and send_queue.locked_for. A table made just above has them already.
        for (final (table, column) in <(TableInfo, GeneratedColumn)>[
          (pushInbox, pushInbox.content),
          (sendQueueRows, sendQueueRows.lockedFor),
        ]) {
          final has = await customSelect(
            'SELECT 1 FROM pragma_table_info(?) WHERE name = ?',
            variables: [Variable(table.actualTableName), Variable(column.name)],
          ).get();
          if (has.isEmpty) await m.addColumn(table, column);
        }
      }
    },
  );
}

/// A push_inbox row is shown only until the real messages row exists: every insert or update of that message deletes it, so no Dart write path can forget it.
const _pushInboxTriggers = <String>[
  'CREATE TRIGGER IF NOT EXISTS push_inbox_ai AFTER INSERT ON messages BEGIN DELETE FROM push_inbox WHERE message_id = new.id; END',
  'CREATE TRIGGER IF NOT EXISTS push_inbox_au AFTER UPDATE ON messages BEGIN DELETE FROM push_inbox WHERE message_id = new.id; END',
];

/// A ballot goes with its message: removed from the phone, or deleted for everyone.
const _pollBallotTriggers = <String>[
  'CREATE TRIGGER IF NOT EXISTS poll_ballots_ad AFTER DELETE ON messages BEGIN DELETE FROM poll_ballots WHERE message_id = old.id; END',
  'CREATE TRIGGER IF NOT EXISTS poll_ballots_au AFTER UPDATE ON messages WHEN new.deleted IS NOT NULL BEGIN DELETE FROM poll_ballots WHERE message_id = new.id; END',
];

/// A message removed from the phone takes its backup rows with it, whichever
/// Dart path removed it.
const _backupTriggers = <String>[
  'CREATE TRIGGER IF NOT EXISTS messages_backup_delete AFTER DELETE ON messages BEGIN DELETE FROM backup_sent WHERE message_id = old.id; DELETE FROM backup_saved WHERE message_id = old.id; DELETE FROM backup_skipped WHERE message_id = old.id; END',
];

/// Full-text index over the folded body: FTS5 with the trigram tokenizer, so a
/// query of 3+ characters matches anywhere inside a word. External-content table
/// kept in sync by triggers.
const _ftsStatements = <String>[
  "CREATE VIRTUAL TABLE messages_fts USING fts5(body_folded, content='messages', content_rowid='rowid', tokenize='trigram')",
  'CREATE TRIGGER messages_fts_ai AFTER INSERT ON messages BEGIN INSERT INTO messages_fts(rowid, body_folded) VALUES (new.rowid, new.body_folded); END',
  "CREATE TRIGGER messages_fts_ad AFTER DELETE ON messages BEGIN INSERT INTO messages_fts(messages_fts, rowid, body_folded) VALUES ('delete', old.rowid, old.body_folded); END",
  "CREATE TRIGGER messages_fts_au AFTER UPDATE ON messages BEGIN INSERT INTO messages_fts(messages_fts, rowid, body_folded) VALUES ('delete', old.rowid, old.body_folded); INSERT INTO messages_fts(rowid, body_folded) VALUES (new.rowid, new.body_folded); END",
];

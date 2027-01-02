import 'dart:io' show sleep;

import 'package:sqlite3/sqlite3.dart';

import '../../chat/data/store/drift_message_store.dart' show heldMetaKey;
import '../domain/security_code_store.dart' show groupHeldSlot;

// heldTimeUnknown: "private, time not known". The phone's clock must never decide which plain texts show locked; the app lowers this to the server's time (earliest stays).
const _heldTimeUnknown = 253370764800000000;

/// Saves a message the notification opened into push_inbox of the encrypted store. Returns a fixed reason code, never text, ids or keys: 'saved', 'inbox_budget' (less than 500 ms of push time left), 'inbox_old_schema' (user_version < 5, or < 8 with a [content]: the app has not migrated yet), 'inbox_busy' (the store stayed locked until the cap), 'inbox_skip' (the message or its chat was not eligible: the real row exists, or the chat is not in the store), 'inbox_error'. Never throws, never creates a file or a table, never deletes or recreates anything. [content] is the opened envelope of a message that is not a text; [body] then holds its notification words.
///
/// With [peerKnown] false (the caller found no partner in the store) no row is ever saved; only a chat that has no row gets the private mark, asked inside the same transaction. [group]: the message is a locked group's, and its mark says so.
String writePushInbox({
  required String path,
  required String keyHex,
  required String conversationId,
  required String messageId,
  required String peerUserId,
  required String body,
  String? content,
  required String sealed,
  required int receivedAtMicros,
  required int budgetMs,
  bool peerKnown = true,
  bool group = false,
}) {
  if (budgetMs < 500) return 'inbox_budget';

  final cap = (budgetMs - 250).clamp(0, 500);
  final clock = Stopwatch()..start();

  while (true) {
    try {
      return _write(
        path: path,
        keyHex: keyHex,
        conversationId: conversationId,
        messageId: messageId,
        peerUserId: peerUserId,
        body: body,
        content: content,
        sealed: sealed,
        receivedAtMicros: receivedAtMicros,
        peerKnown: peerKnown,
        group: group,
      );
    } on SqliteException catch (e) {
      // PRAGMA busy_timeout alone fails at once on this build, hence the manual retry.
      final busy = e.resultCode == 5 || e.resultCode == 6;
      if (!busy) return 'inbox_error';
      if (clock.elapsedMilliseconds >= cap) return 'inbox_busy';
      sleep(const Duration(milliseconds: 25));
    } catch (_) {
      return 'inbox_error';
    }
  }
}

String _write({
  required String path,
  required String keyHex,
  required String conversationId,
  required String messageId,
  required String peerUserId,
  required String body,
  required String? content,
  required String sealed,
  required int receivedAtMicros,
  required bool peerKnown,
  required bool group,
}) {
  final db = sqlite3.open(path, mode: OpenMode.readWrite); // never creates
  try {
    db.execute('PRAGMA key = "x\'$keyHex\'";');
    db.execute('PRAGMA busy_timeout = 100;');
    if (db.select('PRAGMA cipher;').isEmpty) return 'inbox_error';
    final version = db.select('PRAGMA user_version;').first.values.first as int;
    if (version < (content == null ? 5 : 8)) return 'inbox_old_schema';
    db.execute('BEGIN IMMEDIATE;');
    try {
      if (peerKnown) {
        db.execute(
          'INSERT OR IGNORE INTO push_inbox(message_id, conversation_id, sender_id, body, sealed, received_at${content == null ? '' : ', content'}) SELECT ?, ?, ?, ?, ?, ?${content == null ? '' : ', ?'} WHERE NOT EXISTS (SELECT 1 FROM messages WHERE id = ?) AND EXISTS (SELECT 1 FROM conversations WHERE id = ?) AND NOT EXISTS (SELECT 1 FROM meta WHERE key = ?);',
          [
            messageId,
            conversationId,
            peerUserId,
            body,
            sealed,
            receivedAtMicros,
            ?content,
            messageId,
            conversationId,
            'vanished:$conversationId:$messageId',
          ],
        );
      }
      final saved = peerKnown && db.updatedRows == 1;
      final mark =
          saved ||
          db.select('SELECT 1 FROM conversations WHERE id = ?;', [
            conversationId,
          ]).isEmpty;
      if (mark) {
        // Same transaction as the row. A chat the phone does not know yet is marked without a row (fail closed). The earliest time stays. The group mark first, as in the app.
        for (final slot in [
          if (group) groupHeldSlot(conversationId),
          conversationId,
        ]) {
          db.execute(
            r"INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value WHERE meta.value = '' OR meta.value GLOB '*[^0-9]*' OR CAST(meta.value AS INTEGER) > CAST(excluded.value AS INTEGER);",
            [heldMetaKey(slot), _heldTimeUnknown.toString()],
          );
        }
      }
      db.execute('COMMIT;');
      return saved ? 'saved' : 'inbox_skip';
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  } finally {
    db.close();
  }
}

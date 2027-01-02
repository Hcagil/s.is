import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../backup/domain/backup.dart';
import '../../../backup/domain/backup_server.dart';
import '../../domain/encrypted_message_repository.dart';
import '../../domain/message.dart';
import '../../domain/message_envelope.dart';
import '../../domain/reaction_envelope.dart';
import 'drift_message_store.dart';
import 'message_row_mapper.dart';
import 'store_database.dart';

// Invalid JSON in one row must not fail the whole query.
const _seal =
    "CASE WHEN json_valid(m.extra) THEN json_extract(m.extra, '\$.sh') END";

// The hash alone, without the time of an edit (see readSealed).
const _sh =
    "CASE WHEN instr($_seal, '.') > 0 THEN substr($_seal, 1, instr($_seal, '.') - 1) ELSE $_seal END";

/// What the phone's encrypted store holds that the backup does not yet have.
final class DriftBackupSource implements BackupSource {
  DriftBackupSource(this._store);

  static const _pauseKey = 'backup_paused_until';

  final DriftMessageStore _store;

  @override
  Future<List<BackupItem>> pending(
    BackupRowKind kind, {
    required String me,
    required int? version,
    BackupItem? after,
    int limit = 50,
  }) async {
    // null = the read failed (or the store is gone): never "nothing to save".
    final result = await _store.run<List<BackupItem>?>(
      null,
      (db) => kind == BackupRowKind.message
          ? _messages(db, me, version ?? -1, after, limit)
          : _reactions(db, version ?? -1, after, limit),
    );
    if (result == null) throw StateError('backup read failed');
    return result;
  }

  // Only texts that were locked on the server: a received one (it carries the
  // hash it was opened from) or an own one. Every row is returned, so paging
  // keeps working; `changed` rows are never sent.
  Future<List<BackupItem>> _messages(
    StoreDatabase db,
    String me,
    int version,
    BackupItem? after,
    int limit,
  ) async {
    final rows = await db
        .customSelect(
          '''
SELECT m.*, s.cipher_hash AS b_cipher, s.content_hash AS b_content,
  COALESCE(CASE WHEN m.sender_id = ?3 THEN s.cipher_hash ELSE $_sh END, '') || '|' || COALESCE(m.edited_at, '') AS b_judged
FROM messages m
LEFT JOIN backup_sent s ON s.message_id = m.id
LEFT JOIN backup_saved v ON v.version = ?1 AND v.message_id = m.id AND v.actor = ?2
LEFT JOIN backup_skipped k ON k.message_id = m.id AND k.actor = ?2
  AND k.judged = COALESCE(CASE WHEN m.sender_id = ?3 THEN s.cipher_hash ELSE $_sh END, '') || '|' || COALESCE(m.edited_at, '')
WHERE m.deleted IS NULL
  AND (json_valid(m.extra) = 0 OR $_sh IS NOT NULL OR m.sender_id = ?3)
  AND (v.saved_hash IS NULL OR v.saved_hash <> COALESCE(s.cipher_hash, $_sh, v.saved_hash))
  AND k.message_id IS NULL
  AND (m.created_at > ?4 OR (m.created_at = ?4 AND m.id > ?5))
ORDER BY m.created_at, m.id
LIMIT ?6
''',
          variables: [
            Variable.withInt(version),
            Variable.withString(backupNoActor),
            Variable.withString(me),
            Variable.withInt(after?.order ?? -1),
            Variable.withString(after?.message ?? ''),
            Variable.withInt(limit),
          ],
        )
        .get();
    final items = <BackupItem>[];
    for (final r in rows) {
      try {
        final stored = db.messages.map(r.data);
        final m = messageFromRow(stored);
        final own = m.senderId == me;
        final noted = r.readNullable<String>('b_content');
        items.add(
          BackupItem(
            chat: m.conversationId,
            message: m.id,
            sender: m.senderId,
            actor: backupNoActor,
            kind: BackupRowKind.message,
            order: stored.createdAt,
            // Own: the hash noted when it was sent, never one read back.
            hash: own
                ? r.readNullable<String>('b_cipher')
                : switch (m.sealed) {
                    final sealed? => readSealed(sealed).hash,
                    null => null,
                  },
            changed:
                isLockedPlaceholder(m.body) ||
                (own && noted != null && noted != backupContentHash(m)),
            editedHere: m.editedAt != null,
            judged: r.read<String>('b_judged'),
            content: Uint8List.fromList(utf8.encode(_envelopeOf(m))),
          ),
        );
      } catch (_) {
        items.add(
          BackupItem(
            chat: r.read<String>('conversation_id'),
            message: r.read<String>('id'),
            sender: r.read<String>('sender_id'),
            actor: backupNoActor,
            kind: BackupRowKind.message,
            order: r.read<int>('created_at'),
            hash: null,
            changed: false,
            editedHere: false,
            judged: '',
            content: Uint8List(0),
            broken: true,
          ),
        );
      }
    }
    return items;
  }

  /// A text as ever; any other kind with everything its envelope held.
  static String _envelopeOf(Message m) {
    final content = LockedContent.of(m);
    return content.rich
        ? encodeContent(
            m.id,
            content,
            chat: m.conversationId,
            edit: readSealed(m.sealed ?? '').edit,
          )
        : encodeEnvelope(id: m.id, text: m.body, card: m.linkPreview);
  }

  Future<List<BackupItem>> _reactions(
    StoreDatabase db,
    int version,
    BackupItem? after,
    int limit,
  ) async {
    final rows = await db
        .customSelect(
          '''
SELECT r.message_id, r.user_id, r.sealed, r.emoji, m.conversation_id, m.sender_id
FROM reaction_plains r
JOIN messages m ON m.id = r.message_id
LEFT JOIN backup_saved v ON v.version = ?1 AND v.message_id = r.message_id AND v.actor = r.user_id
WHERE m.deleted IS NULL
  AND (v.saved_hash IS NULL OR v.saved_hash <> r.sealed)
  AND (r.message_id > ?2 OR (r.message_id = ?2 AND r.user_id > ?3))
ORDER BY r.message_id, r.user_id
LIMIT ?4
''',
          variables: [
            Variable.withInt(version),
            Variable.withString(after?.message ?? ''),
            Variable.withString(after?.actor ?? ''),
            Variable.withInt(limit),
          ],
        )
        .get();
    return [
      for (final r in rows)
        BackupItem(
          chat: r.read<String>('conversation_id'),
          message: r.read<String>('message_id'),
          sender: r.read<String>('sender_id'),
          actor: r.read<String>('user_id'),
          kind: BackupRowKind.reaction,
          order: 0,
          hash: r.read<String>('sealed'),
          changed: false,
          editedHere: false,
          judged: '',
          content: Uint8List.fromList(
            utf8.encode(
              encodeReactionEnvelope(
                messageId: r.read<String>('message_id'),
                userId: r.read<String>('user_id'),
                emoji: r.read<String>('emoji'),
              ),
            ),
          ),
        ),
    ];
  }

  @override
  Future<void> markSaved(
    int version,
    List<({String message, String actor, String hash})> rows,
  ) async {
    if (rows.isEmpty) return;
    await _store.run<void>(
      null,
      (db) => db.batch((b) {
        for (final row in rows) {
          b.insert(
            db.backupSaved,
            BackupSavedCompanion.insert(
              version: version,
              messageId: row.message,
              actor: row.actor,
              savedHash: row.hash,
            ),
            mode: InsertMode.insertOrReplace,
          );
        }
      }),
      write: true,
    );
  }

  @override
  Future<DateTime?> pausedUntil() => _store.run<DateTime?>(null, (db) async {
    final row = await (db.select(
      db.meta,
    )..where((t) => t.key.equals(_pauseKey))).getSingleOrNull();
    final ms = row == null ? null : int.tryParse(row.value);
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  });

  @override
  Future<void> pauseUntil(DateTime until) => _store.run<void>(null, (db) async {
    await db
        .into(db.meta)
        .insertOnConflictUpdate(
          MetaCompanion.insert(
            key: _pauseKey,
            value: '${until.millisecondsSinceEpoch}',
          ),
        );
  }, write: true);

  @override
  Future<void> markSkipped(
    List<({String message, String actor, String reason, String judged})> rows,
  ) async {
    if (rows.isEmpty) return;
    await _store.run<void>(
      null,
      (db) => db.batch((b) {
        for (final row in rows) {
          b.insert(
            db.backupSkipped,
            BackupSkippedCompanion.insert(
              messageId: row.message,
              actor: row.actor,
              reason: row.reason,
              judged: row.judged,
            ),
            mode: InsertMode.insertOrReplace,
          );
        }
      }),
      write: true,
    );
  }

  @override
  Stream<void> changes() async* {
    final s = await _store.run<Stream<void>?>(
      null,
      (db) async => db
          .tableUpdates(
            TableUpdateQuery.onAllTables([db.messages, db.reactionPlains]),
          )
          .map((_) {}),
    );
    if (s == null) throw StateError('backup read failed');
    yield* s;
  }
}

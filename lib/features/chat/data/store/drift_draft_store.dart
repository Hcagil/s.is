import 'package:drift/drift.dart';

import '../../domain/draft_store.dart';
import 'drift_message_store.dart';
import 'message_row_mapper.dart';
import 'store_database.dart';

/// [DraftStore] in the encrypted on-phone store (table drafts): per member, never synced.
final class DriftDraftStore implements DraftStore {
  DriftDraftStore(this._store);

  final DriftMessageStore _store;

  @override
  Future<StoredDraft?> load(String userId, String conversationId) {
    if (userId != _store.ownerId) return Future.value();
    return _store.run<StoredDraft?>(null, (db) async {
      final row =
          await (db.select(db.drafts)..where(
                (t) =>
                    t.userId.equals(userId) &
                    t.conversationId.equals(conversationId),
              ))
              .getSingleOrNull();
      if (row == null) return null;
      final replyId = row.replyTo;
      final replyRow = replyId == null
          ? null
          : await (db.select(db.messages)..where(
                  (t) =>
                      t.id.equals(replyId) &
                      t.conversationId.equals(conversationId) &
                      t.deleted.isNull(),
                ))
                .getSingleOrNull();
      return StoredDraft(
        text: row.body,
        replyTo: replyRow == null ? null : messageFromRow(replyRow),
      );
      // write: a failed read throws instead of looking like "nothing saved".
    }, write: true);
  }

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyTo,
  ) {
    if (userId != _store.ownerId) return Future.value();
    return _store.run<void>(null, (db) async {
      if (text.isEmpty && replyTo == null) {
        await (db.delete(db.drafts)..where(
              (t) =>
                  t.userId.equals(userId) &
                  t.conversationId.equals(conversationId),
            ))
            .go();
        return;
      }
      await db
          .into(db.drafts)
          .insertOnConflictUpdate(
            DraftsCompanion.insert(
              userId: userId,
              conversationId: conversationId,
              body: text,
              replyTo: Value(replyTo),
            ),
          );
    }, write: true);
  }
}

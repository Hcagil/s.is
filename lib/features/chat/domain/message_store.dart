import 'message.dart';

/// What the phone knows about how much of one chat's history it holds.
final class StoredSync {
  const StoredSync({this.newestAt, this.contiguousFrom, this.complete = false});

  /// Time of the newest stored message of the last server page.
  final DateTime? newestAt;

  /// Oldest message time such that every message from there up to [newestAt]
  /// is stored (no gap).
  final DateTime? contiguousFrom;

  /// True once the first message of the chat is stored (nothing older exists).
  final bool complete;
}

/// Where the account-wide change feed was read up to: the server row time and
/// id of the last change applied.
final class ChangeCursor {
  const ChangeCursor(this.updatedAt, this.id);
  final DateTime updatedAt;
  final String id;
}

/// A store write failed after its retries. Carries no message on purpose: the SQL error text can hold the row being written (message text, ciphertext).
final class StoreWriteException implements Exception {
  const StoreWriteException([this.cause]);

  /// The first database error of the failed write (never printed: it can hold row data).
  final Object? cause;

  @override
  String toString() => 'StoreWriteException';
}

/// What removed messages or one deleted chat still have outside the database: the kept files of [messageIds] and the cached copies at [cachePaths].
typedef ChatLeftover = ({List<String> messageIds, List<String> cachePaths});

/// A [MessageStore] that notes, in the same write that removes a message or deletes a chat, what of it is still to be erased, so an app killed in between finishes later.
abstract interface class LeftoverStore {
  /// The open notes by key; empty when the read fails.
  Future<Map<String, ChatLeftover>> leftovers();

  /// The note [key] is done with.
  Future<void> leftoverErased(String key);

  /// Keeps the note [key] with only what is [left].
  Future<void> leftoverKept(String key, ChatLeftover left);

  /// Called after a write that left a new note.
  set onLeftover(void Function()? run);
}

/// The messages kept on the phone (encrypted at rest), so a chat can show at
/// once, before the server answers, and be searched on the phone.
///
/// Reads never throw: the store is a convenience for the first frame and for
/// search, never the source of truth. A failed read returns an empty/null
/// value. A write that still fails after its retries throws
/// [StoreWriteException] (never silently skipped), and so does a write on a
/// closed store; an erased or owner-less store skips writes on purpose.
/// Which chats were deleted from this phone, as read before a server request.
/// Only the store reads inside it.
typedef DeleteStamp = Map<String, String>;

abstract interface class MessageStore {
  /// Newest [limit] stored messages of [conversationId], oldest first.
  Future<List<Message>> newest(String conversationId, {int limit = 50});

  /// Up to [limit] stored messages strictly older than [before], oldest first.
  Future<List<Message>> older(
    String conversationId,
    DateTime before, {
    int limit = 50,
  });

  /// Up to [each] stored messages on each side of [messageId] plus that
  /// message, oldest first; empty when [messageId] is not stored.
  Future<List<Message>> around(
    String conversationId,
    String messageId, {
    int each = 50,
  });

  /// The stamp of a server request: take it BEFORE asking and hand it, as
  /// askedAt, to the write of that answer. It covers every chat, also one not
  /// known yet. A read that fails (tried once) THROWS (never an empty
  /// stamp, the rule of [cursor]); the caller then does not save the answer.
  Future<DeleteStamp> deleteStamp();

  /// Inserts or replaces [messages] by id, in one transaction. A pending
  /// message is never stored.
  ///
  /// With [askedAt], rows of a chat deleted from this phone after the stamp
  /// was taken are not written, also when the chat has started again since;
  /// other chats' rows are written; never an error. Without it (live and own
  /// sent rows) nothing is left out for that reason.
  ///
  /// Returns the ids of [messages] that are in the store after the write.
  Future<Set<String>> upsertAll(List<Message> messages, {DeleteStamp? askedAt});

  /// Applies a page the server just returned for [conversationId] (oldest
  /// first) in one transaction: upserts it, deletes stored rows of the same
  /// time range that the server no longer returns (everything, when
  /// [reachedStart]; never rows newer than the page's newest; an empty page
  /// deletes nothing unless [reachedStart]), and moves the chat's [StoredSync]. [reachedStart] is
  /// true when the page is shorter than the page size, i.e. it holds the
  /// first message. [asked] is the ids of this chat that were stored when the
  /// page was asked for (read before the request went out); only those are
  /// ever deleted, so a row written later is never dropped by an older answer.
  /// When not [reachedStart], a row at the same instant as the page's oldest is
  /// kept (the page may have been cut there).
  ///
  /// When the chat was deleted from this phone after [askedAt] was taken,
  /// nothing at all changes (no row written or deleted, no sync state), also
  /// when the chat has started again since; never an error.
  Future<void> reconcilePage(
    String conversationId,
    List<Message> page, {
    required Set<String> asked,
    required bool reachedStart,
    DeleteStamp? askedAt,
  });

  /// Stores an OLDER page of [conversationId] (oldest first), fetched by the
  /// background fill: upserts it in one transaction and lowers the chat's
  /// contiguousFrom to the page's oldest row. Unlike [reconcilePage] it never
  /// moves newestAt and deletes nothing. [reachedStart] marks the chat complete
  /// (the page was short, so it holds the first message). Does nothing when the
  /// chat has no sync state yet (no newest page was reconciled first).
  ///
  /// When the chat was deleted from this phone after [askedAt] was taken,
  /// nothing at all changes, also when the chat has started again since; never
  /// an error.
  Future<void> extendOlder(
    String conversationId,
    List<Message> page, {
    required bool reachedStart,
    DeleteStamp? askedAt,
  });

  /// Removes one stored message (hidden for me, vanished).
  Future<void> remove(String messageId);

  /// Removes every stored message and the sync state of [conversationId].
  Future<void> deleteConversation(String conversationId);

  /// Stored, not deleted messages containing [query], newest first, at most
  /// [limit]. [query] is folded (see foldSearch) here; one that is not
  /// isSearchable returns an empty list. Restricted to [conversationId] when
  /// given.
  Future<List<Message>> search(
    String query, {
    String? conversationId,
    int limit = 100,
  });

  /// The sync state of [conversationId], or null when nothing was stored yet.
  Future<StoredSync?> syncState(String conversationId);

  /// The account-wide change cursor, or null on a fresh store.
  Future<ChangeCursor?> cursor();

  /// Saves the change cursor.
  Future<void> saveCursor(ChangeCursor cursor);

  /// Ids of every stored message of the chat; empty when the read fails.
  Future<Set<String>> messageIds(String conversationId);

  /// Ids of every chat that has stored messages, a sync state or a list row.
  Future<Set<String>> conversationIds();

  /// Closes the store and deletes the database file; used at sign-out.
  Future<void> clear();
}

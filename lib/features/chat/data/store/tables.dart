import 'package:drift/drift.dart';

/// Stored message row.
@DataClassName('StoredMessageRow')
@TableIndex(
  name: 'messages_conversation_created',
  columns: {#conversationId, #createdAt},
)
class Messages extends Table {
  TextColumn get id => text()();

  TextColumn get conversationId => text()();

  TextColumn get senderId => text()();

  IntColumn get createdAt => integer()();

  TextColumn get body => text()();

  TextColumn get bodyFolded => text()();

  IntColumn get editedAt => integer().nullable()();

  TextColumn get deleted => text().nullable()();

  TextColumn get deletedBy => text().nullable()();

  TextColumn get replyTo => text().nullable()();

  BoolColumn get forwarded => boolean().withDefault(const Constant(false))();

  BoolColumn get poll => boolean().withDefault(const Constant(false))();

  BoolColumn get contact => boolean().withDefault(const Constant(false))();

  TextColumn get photoGroup => text().nullable()();

  TextColumn get extra => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'messages';
}

/// Stored conversation row.
@DataClassName('StoredConversationRow')
class Conversations extends Table {
  TextColumn get id => text()();

  TextColumn get json => text()();

  IntColumn get sortAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  String get tableName => 'conversations';
}

/// Stored sync row.
@DataClassName('StoredSyncRow')
class SyncStates extends Table {
  TextColumn get conversationId => text()();

  IntColumn get newestAt => integer().nullable()();

  IntColumn get contiguousFrom => integer().nullable()();

  BoolColumn get complete => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {conversationId};

  @override
  String get tableName => 'sync_state';
}

/// Stored meta row.
@DataClassName('StoredMetaRow')
class Meta extends Table {
  TextColumn get key => text()();

  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};

  @override
  String get tableName => 'meta';
}

/// Stored read/delivery mark of one member of one conversation.
@DataClassName('StoredReadMarkRow')
class ReadMarks extends Table {
  TextColumn get conversationId => text()();

  TextColumn get userId => text()();

  BoolColumn get shares => boolean()();

  IntColumn get readAt => integer().nullable()();

  IntColumn get deliveredAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {conversationId, userId};

  @override
  String get tableName => 'read_marks';
}

/// Opened locked reaction: the emoji of one member's reaction on one message, keyed by the sha256 of the ciphertext it came from.
@DataClassName('StoredReactionPlainRow')
class ReactionPlains extends Table {
  TextColumn get messageId => text()();

  TextColumn get userId => text()();

  TextColumn get sealed => text()();

  TextColumn get emoji => text()();

  IntColumn get savedAt => integer()();

  @override
  Set<Column> get primaryKey => {messageId, userId};

  @override
  String get tableName => 'reaction_plains';
}

/// What one member said about one locked poll: their choice, and for the poll's sender whether it is closed. Keyed by the sha256 of the ciphertext too, because the member's own row is kept from before the server took it ([accepted] false) until it is known which one landed.
@DataClassName('StoredPollBallotRow')
class PollBallots extends Table {
  TextColumn get messageId => text()();

  TextColumn get userId => text()();

  TextColumn get sealed => text()();

  TextColumn get conversationId => text()();

  /// Grows with every change of this member; an older one never replaces a newer one.
  IntColumn get seq => integer()();

  /// Bit n = option n.
  IntColumn get choices => integer()();

  BoolColumn get closed => boolean().withDefault(const Constant(false))();

  /// The other member's choice as the closing sender counted it, same bits.
  IntColumn get counted => integer().withDefault(const Constant(0))();

  /// A group's result as the closing sender counted it (encodePollTotals).
  TextColumn get totals => text().nullable()();

  BoolColumn get accepted => boolean()();

  @override
  Set<Column> get primaryKey => {messageId, userId, sealed};

  @override
  String get tableName => 'poll_ballots';
}

/// Stored Olm session with one contact (pickle encrypted with the pickle key).
@DataClassName('StoredOlmSessionRow')
class OlmSessions extends Table {
  TextColumn get sessionId => text()();

  TextColumn get peerUserId => text()();

  TextColumn get peerIdentityKey => text()();

  TextColumn get pickle => text()();

  /// Microseconds since epoch.
  IntColumn get lastUsedAt => integer()();

  @override
  Set<Column> get primaryKey => {sessionId};

  @override
  String get tableName => 'olm_sessions';
}

/// One queued send of one member (record = encodeQueue of that single record), with its ciphertext once locked.
@DataClassName('StoredSendQueueRow')
class SendQueueRows extends Table {
  TextColumn get userId => text()();

  TextColumn get id => text()();

  IntColumn get position => integer()();

  TextColumn get record => text()();

  TextColumn get ciphertext => text().nullable()();

  IntColumn get olmType => integer().nullable()();

  /// The identity key of the phone the ciphertext is for.
  TextColumn get lockedFor => text().nullable()();

  @override
  Set<Column> get primaryKey => {userId, id};

  @override
  String get tableName => 'send_queue';
}

/// A decrypted message the notification saved while the app was closed: shown only, never a stored message; a trigger deletes it when the real messages row lands.
@DataClassName('StoredPushInboxRow')
class PushInbox extends Table {
  TextColumn get messageId => text()();

  TextColumn get conversationId => text()();

  TextColumn get senderId => text()();

  TextColumn get body => text()();

  /// The whole opened envelope of a message that is not a text (see encodeContent), so the first frame shows a photo as a photo; null for a text.
  TextColumn get content => text().nullable()();

  /// sha256 hex of the ciphertext the body was opened from.
  TextColumn get sealed => text()();

  /// Local clock, microseconds since epoch.
  IntColumn get receivedAt => integer()();

  @override
  Set<Column> get primaryKey => {messageId};

  @override
  String get tableName => 'push_inbox';
}

/// The unsent text and reply target of one chat of one account, never synced.
@DataClassName('StoredDraftRow')
class Drafts extends Table {
  TextColumn get userId => text()();

  TextColumn get conversationId => text()();

  TextColumn get body => text()();

  TextColumn get replyTo => text().nullable()();

  @override
  Set<Column> get primaryKey => {userId, conversationId};

  @override
  String get tableName => 'drafts';
}

/// Own locked texts: the hash of the ciphertext this phone sent and of the
/// content locked in it.
@DataClassName('StoredBackupSentRow')
class BackupSent extends Table {
  TextColumn get messageId => text()();

  TextColumn get cipherHash => text()();

  TextColumn get contentHash => text()();

  @override
  Set<Column> get primaryKey => {messageId};

  @override
  String get tableName => 'backup_sent';
}

/// What the server has in each backup version: the hash that was sent.
@DataClassName('StoredBackupSavedRow')
class BackupSaved extends Table {
  IntColumn get version => integer()();

  TextColumn get messageId => text()();

  TextColumn get actor => text()();

  TextColumn get savedHash => text()();

  @override
  Set<Column> get primaryKey => {version, messageId, actor};

  @override
  String get tableName => 'backup_saved';
}

/// Rows that can never be saved, with why and what they were judged by.
@DataClassName('StoredBackupSkippedRow')
class BackupSkipped extends Table {
  TextColumn get messageId => text()();

  TextColumn get actor => text()();

  TextColumn get reason => text()();

  TextColumn get judged => text()();

  @override
  Set<Column> get primaryKey => {messageId, actor};

  @override
  String get tableName => 'backup_skipped';
}

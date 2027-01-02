import 'dart:convert';
import 'dart:io' show sleep;

import 'package:sqlite3/sqlite3.dart';

import '../../chat/data/store/drift_message_store.dart' show heldMetaKey;
import '../../chat/data/store/message_row_mapper.dart';
import '../../chat/data/store/store_database.dart' show StoredMessageRow;
import '../../chat/domain/encrypted_message_repository.dart';
import '../../chat/domain/message.dart';
import '../domain/security_code_store.dart' show groupHeldSlot;
import 'drift_group_engine.dart' show groupInMetaKey;

final _uuidShape = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// True when [extra] (messages.extra JSON) is a map with a top-level, non-null 'lat': a shared place. Bad JSON or no lat is false. Same rule as json_extract(extra, '$.lat') IS NOT NULL on the iPhone.
bool _extraHasLat(Object? extra) {
  if (extra is! String) return false;
  try {
    final x = jsonDecode(extra);
    return x is Map && x['lat'] != null;
  } on FormatException {
    return false;
  }
}

/// The message of a row of the messages table (all columns); null when it cannot be read.
Message? _message(Row r) {
  try {
    return messageFromRow(
      StoredMessageRow(
        id: r['id'] as String,
        conversationId: r['conversation_id'] as String,
        senderId: r['sender_id'] as String,
        createdAt: r['created_at'] as int,
        body: r['body'] as String,
        bodyFolded: '',
        forwarded: false,
        poll: r['poll'] != 0,
        contact: r['contact'] != 0,
        photoGroup: r['photo_group'] as String?,
        extra: r['extra'] as String?,
      ),
    );
  } catch (_) {
    return null;
  }
}

/// One stored Olm session row (pickle is still encrypted with the pickle key).
final class PeekSession {
  const PeekSession({
    required this.sessionId,
    required this.peerUserId,
    required this.peerIdentityKey,
    required this.pickle,
  });

  final String sessionId;
  final String peerUserId;
  final String peerIdentityKey;
  final String pickle;
}

/// What a notification reads from the store: owner, the conversation's peer, a stored plaintext, the account pickle and the peer's sessions.
final class PeekRows {
  const PeekRows({
    required this.ownerId,
    required this.peerUserId,
    required this.storedBody,
    required this.account,
    required this.sessions,
    this.keyPeers = const [],
    this.peerName,
    this.storedSenderId,
    this.stored,
    this.storedSpecial = false,
    this.groupHeld,
    this.isGroup = false,
    this.older = const {},
  });

  /// Meta key 'owner_id'.
  final String? ownerId;

  /// The conversation's other member id, null if unknown.
  final String? peerUserId;

  /// The other member's display name from the phone's own copy of the chat (json other.name), null if unknown or empty.
  final String? peerName;

  /// messages.body of the message id; null if no such row or the row is deleted.
  final String? storedBody;

  /// messages.sender_id of that same row; null when no row or deleted.
  final String? storedSenderId;

  /// That same row as a message (a photo with its file, a place...); null when no row, deleted or unreadable.
  final Message? stored;

  /// True when the stored row is a poll, a contact or a shared place: its body carries more than text (phone number, address), so no alert quotes it.
  final bool storedSpecial;

  /// Text of the chat's OLDER messages (message id -> notification words) already in the store: push_inbox first, else a readable messages body sent by the peer. Empty unless olderIds was given.
  final Map<String, String> older;

  /// What opens the messages of the group session given to readPeekRows (JSON, see drift_group_engine.dart); null when this phone does not have it.
  final String? groupHeld;

  /// The phone knows this chat, and it is not one-to-one.
  final bool isGroup;

  /// Meta key 'olm_account' (account pickle).
  final String? account;

  /// Sessions of [peerUserId], newest lastUsedAt first; empty if [peerUserId] is null.
  final List<PeekSession> sessions;

  /// peer_user_id of every stored session whose peer_identity_key equals the senderKey given to readPeekRows; empty when none or no senderKey.
  final List<String> keyPeers;
}

/// Null on ANY failure (missing file, wrong key, busy, corrupt, no cipher build). Never throws, never writes.
PeekRows? readPeekRows({
  required String path,
  required String keyHex,
  required String conversationId,
  required String messageId,
  String? senderKey,
  String? senderId,
  List<String> olderIds = const [],
  String Function(Message)? words,
  String? groupSession,
}) {
  // A busy or locked store (SQLITE_BUSY 5, SQLITE_LOCKED 6) is retried for at most about 1 s in total; PRAGMA busy_timeout alone fails at once on this build.
  final clock = Stopwatch()..start();
  while (true) {
    try {
      return _readPeekRows(
        path,
        keyHex,
        conversationId,
        messageId,
        senderKey,
        senderId,
        olderIds,
        words ?? (m) => m.body,
        groupSession,
      );
    } on SqliteException catch (e) {
      final busy = e.resultCode == 5 || e.resultCode == 6;
      if (!busy || clock.elapsedMilliseconds >= 1000) return null;
      sleep(const Duration(milliseconds: 25));
    } catch (_) {
      return null;
    }
  }
}

PeekRows? _readPeekRows(
  String path,
  String keyHex,
  String conversationId,
  String messageId,
  String? senderKey,
  String? senderId,
  List<String> olderIds,
  String Function(Message) words,
  String? groupSession,
) {
  {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      db.execute('PRAGMA key = "x\'$keyHex\'";');
      db.execute('PRAGMA busy_timeout = 1000;');
      db.execute('PRAGMA query_only = 1;');
      if (db.select('PRAGMA cipher;').isEmpty) return null;

      db.execute('BEGIN;');
      try {
        String? meta(String key) {
          final r = db.select('SELECT value FROM meta WHERE key = ?;', [key]);
          return r.isEmpty ? null : r.first['value'] as String;
        }

        String? peerUserId;
        String? peerName;
        final conv = db.select('SELECT json FROM conversations WHERE id = ?;', [
          conversationId,
        ]);
        if (conv.isNotEmpty) {
          try {
            final json = jsonDecode(conv.first['json'] as String);
            final other = json is Map ? json['other'] : null;
            final id = other is Map ? other['id'] : null;
            if (id is String) peerUserId = id;
            final name = other is Map ? other['name'] : null;
            if (name is String && name.isNotEmpty) peerName = name;
          } on FormatException {
            // An unreadable snapshot means an unknown peer, not a failure.
          }
        }

        final msg = db.select(
          'SELECT * FROM messages WHERE id = ? AND conversation_id = ?;',
          [messageId, conversationId],
        );
        final storedBody = msg.isNotEmpty && msg.first['deleted'] == null
            ? msg.first['body'] as String
            : null;
        final storedSenderId = msg.isNotEmpty && msg.first['deleted'] == null
            ? msg.first['sender_id'] as String
            : null;
        final stored = storedBody == null ? null : _message(msg.first);
        final storedSpecial =
            msg.isNotEmpty &&
            msg.first['deleted'] == null &&
            ((msg.first['poll'] is int && msg.first['poll'] != 0) ||
                (msg.first['contact'] is int && msg.first['contact'] != 0) ||
                _extraHasLat(msg.first['extra']));

        final lookupPeer = peerUserId ?? senderId;
        final sessions = lookupPeer == null
            ? <PeekSession>[]
            : [
                for (final row in db.select(
                  'SELECT session_id, peer_user_id, peer_identity_key, pickle '
                  'FROM olm_sessions WHERE peer_user_id = ? '
                  'ORDER BY last_used_at DESC;',
                  [lookupPeer],
                ))
                  PeekSession(
                    sessionId: row['session_id'] as String,
                    peerUserId: row['peer_user_id'] as String,
                    peerIdentityKey: row['peer_identity_key'] as String,
                    pickle: row['pickle'] as String,
                  ),
              ];

        // The stored sessions that already carry this key, for any peer (the peek refuses a key that belongs to someone else).
        final keyPeers = senderKey == null
            ? <String>[]
            : [
                for (final row in db.select(
                  'SELECT DISTINCT peer_user_id FROM olm_sessions '
                  'WHERE peer_identity_key = ?;',
                  [senderKey],
                ))
                  row['peer_user_id'] as String,
              ];

        final older = <String, String>{};
        final hasInbox = db
            .select(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'push_inbox';",
            )
            .isNotEmpty;
        // Max 50 ids, uuid shape only; anything else is skipped.
        for (final id in olderIds.take(50)) {
          if (!_uuidShape.hasMatch(id)) continue;
          if (hasInbox) {
            final r = db.select(
              'SELECT body FROM push_inbox WHERE message_id = ? AND conversation_id = ?;',
              [id, conversationId],
            );
            if (r.isNotEmpty) {
              older[id] = r.first['body'] as String;
              continue;
            }
          }
          final m = db.select(
            'SELECT * FROM messages WHERE id = ? AND conversation_id = ? AND deleted IS NULL;',
            [id, conversationId],
          );
          if (m.isNotEmpty &&
              peerUserId != null &&
              m.first['sender_id'] == peerUserId) {
            final b = m.first['body'] as String;
            if (isLockedPlaceholder(b)) continue;
            final message = _message(m.first);
            older[id] = message == null ? b : words(message);
          }
        }

        return PeekRows(
          ownerId: meta('owner_id'),
          peerUserId: peerUserId,
          peerName: peerName,
          storedBody: storedBody,
          storedSenderId: storedSenderId,
          stored: stored,
          storedSpecial: storedSpecial,
          groupHeld: groupSession == null
              ? null
              : meta(groupInMetaKey(groupSession)),
          isGroup:
              (conv.isNotEmpty && peerUserId == null) ||
              meta(heldMetaKey(groupHeldSlot(conversationId))) != null,
          account: meta('olm_account'),
          sessions: sessions,
          keyPeers: keyPeers,
          older: older,
        );
      } finally {
        db.execute('COMMIT;');
      }
    } finally {
      db.close();
    }
  }
}

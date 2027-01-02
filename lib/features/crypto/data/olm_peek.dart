import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../../data/crypto/rust/api/megolm.dart';
import '../../../data/crypto/rust_ready.dart';
import '../../../l10n/app_localizations.dart';
import '../../chat/domain/encrypted_message_repository.dart';
import '../../chat/domain/message.dart';
import '../../chat/domain/message_envelope.dart';
import '../../chat/domain/notice_text.dart';
import '../../chat/domain/reaction_envelope.dart';
import '../domain/group_engine.dart';
import '../domain/key_engine.dart';
import 'olm_key_engine.dart';
import 'olm_peek_store.dart';
import 'push_inbox_writer.dart';

// Shapes of the sender key (43-char base64) and id (uuid) a pre-key push carries.
final _senderKeyShape = RegExp(r'^[A-Za-z0-9+/]{43}$');
final _uuidShape = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// The key of a group message's session that came in the same push, locked for this phone alone.
typedef PushedGroupKey = ({String ciphertext, int olmType});

/// Decrypts a message using session data from [rows] without persisting the result. [onFail] gets a fixed reason code (never text, ids or keys) when it returns null.
/// [onStoredKey] is called when the text was opened and passed every check (a stored session, or the push's own [senderKey] after the shape/peer/key checks); only then may the text be saved by the push.
/// [onContent] gets everything the opened message says and the envelope itself; the returned text alone is empty for, say, a photo.
/// [senderKey] and [senderId] (from a pre-key push) are used only for olmType 0 with no stored session of that peer; they are never returned or logged.
/// A group message (olmType 2) opens with its session ([PeekRows.groupHeld]) or with [groupKey], and only as [senderId]'s in [conversationId]; see [_openGroup].
Future<String?> peekDecrypt({
  required PeekRows rows,
  required List<int> pickleKey,
  required String messageId,
  required String ciphertext,
  required int olmType,
  SessionKeyEngine? engine,
  void Function(String reason)? onFail,
  String? senderKey,
  String? senderId,
  void Function()? onStoredKey,
  void Function(LockedContent content, String envelope)? onContent,
  String? conversationId,
  PushedGroupKey? groupKey,
}) async {
  try {
    String? opened(List<int> plain) {
      final envelope = utf8.decode(plain);
      final content = decodeEnvelope(envelope, messageId, chat: conversationId);
      if (content == null) {
        onFail?.call('decrypt_fail');
        return null;
      }
      onContent?.call(content, envelope);
      onStoredKey?.call();
      return content.text;
    }

    if (olmType == groupOlmType) {
      final plain = await _openGroup(
        rows: rows,
        pickleKey: pickleKey,
        conversationId: conversationId,
        senderId: senderId,
        ciphertext: ciphertext,
        groupKey: groupKey,
        senderKey: senderKey,
        engine: engine,
        onFail: onFail,
      );
      return plain == null ? null : opened(plain);
    }

    final peer =
        rows.peerUserId ??
        // Only a first message in a chat this phone does not know yet; a group is locked with its own keys.
        (olmType == 0 && !rows.isGroup ? senderId : null);
    if (peer == null) {
      onFail?.call('no_peer');
      return null;
    }
    // The push names someone other than the chat's peer: refuse.
    if (senderId != null &&
        rows.peerUserId != null &&
        senderId != rows.peerUserId) {
      onFail?.call('no_peer');
      return null;
    }

    if (olmType != 0 && olmType != 1) {
      onFail?.call('decrypt_fail');
      return null;
    }
    final cipher = OlmCipher(olmType, base64.decode(ciphertext));

    return await _openOlm(
      rows: rows,
      pickleKey: pickleKey,
      peer: peer,
      cipher: cipher,
      engine: engine ?? OlmKeyEngine(),
      senderKey: senderKey,
      senderId: senderId,
      onFail: onFail,
      opened: opened,
    );
  } catch (e) {
    onFail?.call('other:${e.runtimeType}');
    return null;
  }
}

/// Opens [cipher] of [peer] with COPIES of what the store has: one of their sessions, or the account for a message that starts a session. [opened] reads the plaintext; it is called at most once.
Future<T?> _openOlm<T>({
  required PeekRows rows,
  required List<int> pickleKey,
  required String peer,
  required OlmCipher cipher,
  required SessionKeyEngine engine,
  required String? senderKey,
  required String? senderId,
  required void Function(String reason)? onFail,
  required T? Function(List<int> plain) opened,
}) async {
  if (cipher.type == 1) {
    for (final s in rows.sessions) {
      if (s.peerUserId != peer) continue;
      try {
        final session = await engine.restoreSession(s.pickle, pickleKey);
        return opened(session.decrypt(cipher));
      } on KeyEngineException {
        continue;
      }
    }
    onFail?.call(rows.sessions.isEmpty ? 'no_session' : 'decrypt_fail');
    return null;
  } else {
    final id = await engine.preKeySessionId(cipher);
    final session = rows.sessions.where((s) => s.sessionId == id).firstOrNull;
    if (session != null) {
      if (session.peerUserId != peer) {
        onFail?.call('decrypt_fail');
        return null;
      }
      final restored = await engine.restoreSession(session.pickle, pickleKey);
      final List<int> plain;
      try {
        plain = restored.decrypt(cipher);
      } on KeyEngineException {
        onFail?.call('decrypt_fail');
        return null;
      }
      return opened(plain);
    } else {
      if (rows.account == null) {
        onFail?.call('no_session');
        return null;
      }
      final String identityKey;
      if (rows.sessions.isNotEmpty) {
        if (rows.sessions.first.peerUserId != peer) {
          onFail?.call('decrypt_fail');
          return null;
        }
        // A stored session of this peer wins; the push's key is ignored (a key change goes through the app).
        identityKey = rows.sessions.first.peerIdentityKey;
      } else if (senderKey == null || senderId == null) {
        onFail?.call('no_session');
        return null;
      } else if (!_senderKeyShape.hasMatch(senderKey) ||
          !_uuidShape.hasMatch(senderId) ||
          senderId != peer ||
          rows.keyPeers.any((p) => p != peer)) {
        // Bad shape, or the key is already stored for another person.
        onFail?.call('decrypt_fail');
        return null;
      } else {
        identityKey = senderKey;
      }
      final account = await engine.restoreSessionAccount(
        rows.account!,
        pickleKey,
      );
      final List<int> plain;
      try {
        plain = account.createInbound(identityKey, cipher).plaintext;
      } on KeyEngineException {
        onFail?.call('decrypt_fail');
        return null;
      }
      return opened(plain);
    }
  }
}

/// The plaintext of a group message, null with a reason through [onFail]. Its session must be [senderId]'s in [conversationId] and the chat must not be a private one. Without the session on this phone [groupKey] is opened as an Olm message of [senderId], in memory only: neither the Olm session nor the key is stored, the app fetches both itself.
Future<List<int>?> _openGroup({
  required PeekRows rows,
  required List<int> pickleKey,
  required String? conversationId,
  required String? senderId,
  required String ciphertext,
  required PushedGroupKey? groupKey,
  required String? senderKey,
  required SessionKeyEngine? engine,
  required void Function(String reason)? onFail,
}) async {
  if (rows.peerUserId != null || senderId == null || conversationId == null) {
    onFail?.call('no_peer');
    return null;
  }
  final id = groupSessionOf(ciphertext);
  if (id == null) {
    onFail?.call('decrypt_fail');
    return null;
  }
  final message = base64.decode(ciphertext.substring(id.length + 1));
  await ensureRustLib();
  List<int>? plainOf(GroupInbound session) {
    try {
      return session.sessionId() == id
          ? session.decrypt(message: message).plaintext
          : null;
    } catch (_) {
      return null;
    }
  }

  if (rows.groupHeld case final json?) {
    final held = jsonDecode(json) as Map<String, dynamic>;
    final plain = held['c'] == conversationId && held['u'] == senderId
        ? plainOf(
            GroupInbound.fromPickle(
              pickle: held['p'] as String,
              key: pickleKey,
            ),
          )
        : null;
    if (plain == null) onFail?.call('decrypt_fail');
    return plain;
  }
  if (groupKey == null || (groupKey.olmType != 0 && groupKey.olmType != 1)) {
    onFail?.call('no_session');
    return null;
  }
  return _openOlm(
    rows: rows,
    pickleKey: pickleKey,
    peer: senderId,
    cipher: OlmCipher(groupKey.olmType, base64.decode(groupKey.ciphertext)),
    engine: engine ?? OlmKeyEngine(),
    senderKey: senderKey,
    senderId: senderId,
    onFail: onFail,
    opened: (share) {
      List<int>? plain;
      // The words of group_locker.dart _shareOf.
      if (jsonDecode(utf8.decode(share))
          case {
            'v': 1,
            'gs': final String session,
            'g': final String group,
            'u': final String maker,
            'k': final String key,
          }
          when session == id && group == conversationId && maker == senderId) {
        try {
          plain = plainOf(GroupInbound.import_(exported: key));
        } catch (_) {
          // Not a key.
        }
      }
      if (plain == null) onFail?.call('decrypt_fail');
      return plain;
    },
  );
}

/// Reads peek rows and decrypts a message using them without persisting the result.
/// When [budgetLeftMs] is given (Android: the push time left, read at write time) and the text was opened by an stored session or by the push's own sender key after the shape, peer and key checks (the app re-opens the message and replaces the saved text), the text is also saved into push_inbox of the store; [onInbox] gets the fixed result code of that write (see writePushInbox).
/// The saved sender is the chat's peer from the store, never the push's sender; in a group it is [senderId], whose session opened the message.
/// The returned text is what the notification says (see noticeText), in Turkish with [turkish]; [onPicture] gets the key of the small picture a photo or video has. A message that is not a text is saved with its whole envelope.
/// A chat with no row on this phone saves nothing readable; an opened olmType 0 or group push only leaves its private mark there (an olmType 0 one in a chat with a row and no partner, a group, gets nothing).
/// [olderIds] (message ids of the chat's older notification lines) get their text from the store into [onOlder]; nothing is decrypted or written for them.
Future<String?> peekEncryptedText({
  required String storePath,
  required String storeKeyHex,
  required List<int> pickleKey,
  required String ownerId,
  required String conversationId,
  required String messageId,
  required String ciphertext,
  required int olmType,
  void Function(String reason)? onFail,
  void Function(String name)? onPeerName,
  String? senderKey,
  String? senderId,
  int Function()? budgetLeftMs,
  void Function(String code)? onInbox,
  void Function(Map<String, String> older)? onOlder,
  List<String> olderIds = const [],
  bool turkish = false,
  void Function(({String key, bool video}) picture)? onPicture,
  PushedGroupKey? groupKey,
}) async {
  final l10n = lookupAppLocalizations(Locale(turkish ? 'tr' : 'en'));
  final rows = readPeekRows(
    path: storePath,
    keyHex: storeKeyHex,
    conversationId: conversationId,
    messageId: messageId,
    senderKey: senderKey,
    senderId: senderId,
    olderIds: olderIds,
    words: (m) => noticeText(m, l10n),
    groupSession: olmType == groupOlmType ? groupSessionOf(ciphertext) : null,
  );
  if (rows == null) {
    onFail?.call('rows_null');
    return null;
  }
  if (rows.ownerId != ownerId) {
    onFail?.call('owner_mismatch');
    return null;
  }
  if (rows.older.isNotEmpty) onOlder?.call(rows.older);
  // The name shown for this chat comes from the phone's own copy, not from the push.
  final name = rows.peerName;
  if (name != null) onPeerName?.call(name);
  // Whose words these may be: the chat's other member, or in a group the sender the push names (the message opens only as theirs).
  final from = rows.peerUserId ?? (olmType == groupOlmType ? senderId : null);
  // A stored text is the preview only when that person sent it; otherwise fall through to the decrypt path.
  if (rows.storedBody != null &&
      !isLockedPlaceholder(rows.storedBody!) &&
      from != null &&
      rows.storedSenderId == from) {
    final stored = rows.stored;
    if (stored == null) return rows.storedBody;
    if (noticePicture(stored) case final picture?) onPicture?.call(picture);
    return noticeText(stored, l10n);
  }
  var storedKey = false;
  LockedContent? content;
  String? envelope;
  var text = await peekDecrypt(
    rows: rows,
    pickleKey: pickleKey,
    messageId: messageId,
    ciphertext: ciphertext,
    olmType: olmType,
    onFail: onFail,
    senderKey: senderKey,
    senderId: senderId,
    conversationId: conversationId,
    groupKey: groupKey,
    onStoredKey: () => storedKey = true,
    onContent: (c, e) {
      content = c;
      if (c.rich) envelope = e;
    },
  );
  if (content case final c?) {
    final message = c.on(
      Message(
        id: messageId,
        conversationId: conversationId,
        senderId: from ?? '',
        body: '',
        createdAt: DateTime.now(),
      ),
    );
    text = noticeText(message, l10n);
    if (noticePicture(message) case final picture?) onPicture?.call(picture);
  }
  // Debug builds only; fixed words and booleans, never text, ids or keys.
  if (kDebugMode) {
    final path = !storedKey
        ? 'none'
        : (rows.sessions.isEmpty ? 'sk' : 'stored');
    debugPrint(
      'sis.peek path=$path sessions=${rows.sessions.isNotEmpty} storedBody=${rows.storedBody != null}',
    );
  }
  if (text != null && storedKey && budgetLeftMs != null && from != null) {
    final code = writePushInbox(
      path: storePath,
      keyHex: storeKeyHex,
      conversationId: conversationId,
      messageId: messageId,
      peerUserId: from,
      body: text,
      content: envelope,
      // Same hash as the app's own opener (message_opener.dart _openOne).
      sealed: sha256.convert(utf8.encode(ciphertext)).toString(),
      receivedAtMicros: DateTime.now().microsecondsSinceEpoch,
      budgetMs: budgetLeftMs(),
      group: olmType == groupOlmType,
    );
    onInbox?.call(code);
  } else if (text != null &&
      olmType == 0 &&
      budgetLeftMs != null &&
      rows.peerUserId == null &&
      senderId != null &&
      _uuidShape.hasMatch(senderId)) {
    final code = writePushInbox(
      path: storePath,
      keyHex: storeKeyHex,
      conversationId: conversationId,
      messageId: messageId,
      peerUserId: senderId,
      body: '',
      sealed: '',
      receivedAtMicros: 0,
      budgetMs: budgetLeftMs(),
      peerKnown: false,
    );
    onInbox?.call(code);
  }
  return text;
}

/// An opened reaction: its emoji and, when the reacted message is mine and readable, a short quote of it.
typedef PeekedReaction = ({String emoji, String? quote});

/// Opens a reaction push's ciphertext with a session this phone already stores, in memory only: nothing is written. Returns the emoji, or null with a fixed reason code through [onFail] (never text, ids or keys). The chat's peer (from the phone's own copy) must be [reactorId]; only that peer's sessions are tried. In a group it opens with [reactorId]'s group session.
// shortcut: a reaction that opens a brand-new session shows the generic text (no account / createInbound path); upgrade if testers miss it.
Future<String?> peekReactionEmoji({
  required PeekRows rows,
  required List<int> pickleKey,
  required String messageId,
  required String reactorId,
  required String ciphertext,
  required int olmType,
  SessionKeyEngine? engine,
  void Function(String reason)? onFail,
  String? conversationId,
}) async {
  try {
    String? open(List<int> plain) {
      final emoji = decodeReactionEnvelope(
        utf8.decode(plain),
        messageId: messageId,
        userId: reactorId,
      );
      if (emoji == null) onFail?.call('decrypt_fail');
      return emoji;
    }

    if (olmType == groupOlmType) {
      final plain = await _openGroup(
        rows: rows,
        pickleKey: pickleKey,
        conversationId: conversationId,
        senderId: reactorId,
        ciphertext: ciphertext,
        groupKey: null,
        senderKey: null,
        engine: engine,
        onFail: onFail,
      );
      return plain == null ? null : open(plain);
    }

    final peer = rows.peerUserId;
    if (peer == null || peer != reactorId) {
      onFail?.call('no_peer');
      return null;
    }
    if (olmType != 0 && olmType != 1) {
      onFail?.call('decrypt_fail');
      return null;
    }
    final cipher = OlmCipher(olmType, base64.decode(ciphertext));
    engine ??= OlmKeyEngine();
    if (olmType == 1) {
      for (final s in rows.sessions) {
        if (s.peerUserId != peer) continue;
        try {
          final session = await engine.restoreSession(s.pickle, pickleKey);
          return open(session.decrypt(cipher));
        } on KeyEngineException {
          continue;
        }
      }
      onFail?.call(rows.sessions.isEmpty ? 'no_session' : 'decrypt_fail');
      return null;
    }
    final id = await engine.preKeySessionId(cipher);
    final session = rows.sessions.where((s) => s.sessionId == id).firstOrNull;
    if (session == null) {
      onFail?.call('no_session');
      return null;
    }
    if (session.peerUserId != peer) {
      onFail?.call('decrypt_fail');
      return null;
    }
    final restored = await engine.restoreSession(session.pickle, pickleKey);
    final List<int> plain;
    try {
      plain = restored.decrypt(cipher);
    } on KeyEngineException {
      onFail?.call('decrypt_fail');
      return null;
    }
    return open(plain);
  } catch (e) {
    onFail?.call('other:${e.runtimeType}');
    return null;
  }
}

/// Reads the peek rows of the reacted message and opens the reaction (see [peekReactionEmoji]). Writes nothing (no push_inbox, no session). The quote is the reacted message's stored body only when it is my own message ([ownerId] sent it), not deleted, not a poll, contact or shared place (their body holds a phone number or address), not the locked placeholder and not blank; cut to 60 characters plus an ellipsis.
Future<PeekedReaction?> peekReaction({
  required String storePath,
  required String storeKeyHex,
  required List<int> pickleKey,
  required String ownerId,
  required String conversationId,
  required String messageId,
  required String reactorId,
  required String ciphertext,
  required int olmType,
  void Function(String reason)? onFail,
  void Function(String name)? onPeerName,
}) async {
  try {
    final rows = readPeekRows(
      path: storePath,
      keyHex: storeKeyHex,
      conversationId: conversationId,
      messageId: messageId,
      groupSession: olmType == groupOlmType ? groupSessionOf(ciphertext) : null,
    );
    if (rows == null) {
      onFail?.call('rows_null');
      return null;
    }
    if (rows.ownerId != ownerId) {
      onFail?.call('owner_mismatch');
      return null;
    }
    final name = rows.peerName;
    if (name != null) onPeerName?.call(name);
    final emoji = await peekReactionEmoji(
      rows: rows,
      pickleKey: pickleKey,
      messageId: messageId,
      reactorId: reactorId,
      ciphertext: ciphertext,
      olmType: olmType,
      onFail: onFail,
      conversationId: conversationId,
    );
    if (emoji == null) return null;
    final body = rows.storedBody;
    String? quote;
    if (!rows.storedSpecial &&
        rows.storedSenderId == ownerId &&
        body != null &&
        !isLockedPlaceholder(body) &&
        body.trim().isNotEmpty) {
      final cut = body.characters.take(60).toString();
      quote = cut.length < body.length ? '$cut…' : cut;
    }
    return (emoji: emoji, quote: quote);
  } catch (e) {
    onFail?.call('other:${e.runtimeType}');
    return null;
  }
}

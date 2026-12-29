import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../crypto/application/key_directory_controller.dart';
import '../../crypto/domain/key_directory.dart';
import '../../crypto/domain/session_engine.dart';
import '../domain/conversation.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/link_preview.dart';
import '../domain/message_envelope.dart';
import '../domain/reaction_envelope.dart';
import '../domain/send_queue_store.dart';
import 'chat_controllers.dart';
import 'message_opener.dart';
import 'security_code_controller.dart';

/// The server side of locked texts; null until main wires it (tests, unwired builds): texts then go plain.
final encryptedMessageRepositoryProvider =
    Provider<EncryptedMessageRepository?>((_) => null);

/// The saved ciphertext of queued sends; null until main wires it.
final queuedCiphertextsProvider = Provider<QueuedCiphertexts?>((_) => null);

/// Decides whether a text is locked and locks it. See [TextLocker.lock].
final textLockerProvider = Provider<TextLocker>(TextLocker.new);

/// Decides whether a text leaves the phone locked, and locks it.
class TextLocker {
  TextLocker(this._ref);

  final Ref _ref;

  /// The one other member of a direct human chat [conversationId]; Ok(null) for a group, the system chat, an admin chat; Err when the chat is not in the list, even after one re-read (a chat just started may not be in it yet).
  Future<Result<String?>> _peerOf(String conversationId) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt == 1) {
        await _ref.read(conversationListProvider.notifier).reloadQuietly();
      }
      final List<Conversation> list;
      try {
        list = await _ref.read(conversationListProvider.future);
      } catch (e) {
        // A list that could not load now says nothing about this chat: the send waits.
        // The list never loads again by itself, so the first pass may hold an
        // old error.
        if (e is NetworkFailure && e.retryable) {
          if (attempt == 0) continue;
          return Err(e);
        }
        return const Err(DeniedFailure());
      }
      for (final c in list) {
        if (c.id != conversationId) continue;
        if (c.title != null || c.isSystem || c.isAdminChat) {
          return const Ok(null);
        }
        final other = c.other;
        return other == null ? const Err(DeniedFailure()) : Ok(other.userId);
      }
    }
    return const Err(DeniedFailure());
  }

  /// Ok(null): send the text plain (only for a chat that never held a locked text: a group, system or admin chat, a bot or a person with no published keys, or locking is not wired). Ok(locked): send this ciphertext (the envelope of [messageId], [text] and [card] locked for the other member). Err: do NOT send at all (never fall back to plain): keys that fail their signature check, no secure session, a store error, offline.
  /// [queued] true: the send_queue row [messageId] of the member exists; a ciphertext already saved on it by an earlier attempt is returned as it is (a retry sends the same bytes) and a new one is saved on the row in the same transaction as the session. false (a forward): nothing is stored.
  Future<Result<QueuedCiphertext?>> lock({
    required String conversationId,
    required String messageId,
    required String text,
    LinkPreview? card,
    bool queued = false,
  }) async {
    final result = await _seal(
      conversationId: conversationId,
      messageId: messageId,
      queued: queued,
      envelope: () => encodeEnvelope(id: messageId, text: text, card: card),
    );
    if (result case Ok(value: QueuedCiphertext())) {
      await _markPrivate(conversationId);
    }
    return result;
  }

  /// A chat he sent locked in was private. A mark that cannot be written does not stop the locked text.
  Future<void> _markPrivate(String conversationId) async {
    try {
      await _ref
          .read(cipherChatMemoryProvider)
          ?.markHeld(conversationId, DateTime.now());
    } catch (_) {}
  }

  /// Plain only for a chat that never held a locked text; a set or unreadable mark keeps the text waiting.
  Future<Result<QueuedCiphertext?>> _plain(String conversationId) async {
    final memory = _ref.read(cipherChatMemoryProvider);
    if (memory == null) return const Ok(null);
    try {
      if (await memory.heldSince(conversationId) == null) return const Ok(null);
    } catch (_) {}
    return Err(
      NetworkFailure.localized((s) => s.failEncryptionSetup, retryable: true),
    );
  }

  /// The shared body of [lock] and [lockReaction]: [envelope] builds the JSON that is locked.
  Future<Result<QueuedCiphertext?>> _seal({
    required String conversationId,
    required String messageId,
    required String Function() envelope,
    bool queued = false,
  }) async {
    final engine = _ref.read(sessionEngineProvider);
    if (engine == null) return const Ok(null);
    final me = _ref.read(currentUserIdProvider);
    if (me == null) return const Err(DeniedFailure());
    // somebody else signed in during one of the waits below: their keys must not be touched.
    bool gone() => !_ref.mounted || _ref.read(currentUserIdProvider) != me;
    // Saved bytes go first: a retry asks nothing that could change the way.
    if (queued) {
      final QueuedCiphertext? saved;
      try {
        saved = await _ref
            .read(queuedCiphertextsProvider)
            ?.ciphertextOf(me, messageId);
      } catch (_) {
        // Not "none saved": the text waits, so it goes out with the same bytes.
        return Err(
          NetworkFailure.localized((s) => s.failMessageSave, retryable: true),
        );
      }
      if (gone()) return const Err(DeniedFailure());
      if (saved != null) return Ok(saved);
    }
    final peerResult = await _peerOf(conversationId);
    if (gone()) return const Err(DeniedFailure());
    final String peer;
    switch (peerResult) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        return _plain(conversationId);
      case Ok(:final value?):
        peer = value;
    }
    final keys = _ref.read(keyDirectoryControllerProvider.notifier);
    final identity = await keys.identityVerified(peer);
    if (gone()) return const Err(DeniedFailure());
    final ClaimedKeys known;
    switch (identity) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        return _plain(conversationId);
      case Ok(:final value?):
        known = value;
    }
    final json = envelope();
    final target = queued ? QueueTarget(me, messageId) : null;
    var locked = await engine.encrypt(
      peer,
      json,
      peerIdentityKey: known.identityKey,
      queue: target,
    );
    if (gone()) return const Err(DeniedFailure());
    if (locked case Err(failure: SessionPendingFailure())) {
      // A phone that cannot save must not use up one of the partner's keys.
      final Object probe = engine;
      if (probe is WriteProbe && !await probe.canWrite()) {
        return const Err(SessionStoreFailure());
      }
      if (gone()) return const Err(DeniedFailure());
      // No session for this key yet: claim a one-time key once and open one.
      final claimed = await keys.claimVerified(peer);
      if (gone()) return const Err(DeniedFailure());
      final ClaimedKeys fresh;
      switch (claimed) {
        case Err(:final failure):
          return Err(failure);
        case Ok(value: null):
          return const Err(SessionPendingFailure());
        case Ok(:final value?):
          fresh = value;
      }
      if (fresh.identityKey != known.identityKey) {
        return const Err(DeviceKeysFailure());
      }
      // createOutbound drops the peer's old sessions: texts still waiting for them open first.
      try {
        await _ref.read(messageOpenerProvider).openWaiting(peer);
      } catch (_) {}
      if (gone()) return const Err(DeniedFailure());
      final opened = await engine.createOutbound(peer, fresh);
      if (gone()) return const Err(DeniedFailure());
      if (opened case Err(:final failure)) return Err(failure);
      locked = await engine.encrypt(
        peer,
        json,
        peerIdentityKey: known.identityKey,
        queue: target,
      );
    }
    return switch (locked) {
      Ok(:final value) => Ok(QueuedCiphertext(value.ciphertext, value.olmType)),
      Err(:final failure) => Err(failure),
    };
  }

  /// Locks the emoji of the caller's reaction on [messageId] for the other member of the direct chat [conversationId] (envelope: encodeReactionEnvelope, bound to the message and to the caller). Same answers as [lock] (Ok(null): the chat takes a plain reaction, and the server refuses a plain one in a chat already private; Err: do NOT send, never a fallback to plain) but nothing is queued.
  Future<Result<QueuedCiphertext?>> lockReaction({
    required String conversationId,
    required String messageId,
    required String emoji,
  }) {
    final me = _ref.read(currentUserIdProvider);
    if (me == null) return Future.value(const Err(DeniedFailure()));
    // The server caps an emoji at 64 bytes; a longer one would also break the fixed envelope length, so it is refused before anything is locked.
    if (utf8.encode(emoji).length > maxReactionEmojiBytes) {
      return Future.value(const Err(DeniedFailure()));
    }
    return _seal(
      conversationId: conversationId,
      messageId: messageId,
      envelope: () => encodeReactionEnvelope(
        messageId: messageId,
        userId: me,
        emoji: emoji,
      ),
    );
  }
}

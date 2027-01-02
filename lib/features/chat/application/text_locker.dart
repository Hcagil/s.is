import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../crypto/application/key_directory_controller.dart';
import '../../crypto/domain/key_directory.dart';
import '../../crypto/domain/session_engine.dart';
import '../domain/chat_repository.dart';
import '../domain/conversation.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/link_preview.dart';
import '../domain/message_envelope.dart';
import '../domain/message_opener.dart';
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
    // A chat deleted while a message waits is off the list: the server names the other member.
    if (_ref.read(chatRepositoryProvider) case final DirectPeerRepository r) {
      return r.directPeer(conversationId);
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
  }) {
    return _seal(
      conversationId: conversationId,
      messageId: messageId,
      queued: queued,
      envelope: () => encodeEnvelope(id: messageId, text: text, card: card),
    );
  }

  /// A chat he sent locked in was private. A mark that cannot be written does not stop the locked text.
  Future<void> _markPrivate(String conversationId) async {
    try {
      // Private, date not known: the opener brings it down to the real time (markHeld keeps the earliest).
      await _ref
          .read(cipherChatMemoryProvider)
          ?.markHeld(conversationId, DateTime.utc(9999));
    } catch (_) {}
  }

  /// Plain only for a chat that never held a locked text; a set mark refuses, an unreadable one waits.
  Future<Result<QueuedCiphertext?>> _plain(
    String conversationId,
    bool Function() gone,
  ) async {
    final memory = _ref.read(cipherChatMemoryProvider);
    if (memory == null) return const Ok(null);
    final bool held;
    try {
      // The opener is asked before and after the store: a mark written during the wait leaves it.
      final Object opener = _ref.read(messageOpenerProvider);
      bool unwritten() =>
          opener is UnwrittenMarks && opener.unwritten(conversationId);
      final before = unwritten();
      final since = await memory.heldSince(conversationId);
      if (gone()) return const Err(DeniedFailure());
      held = since != null || before || unwritten();
    } catch (_) {
      if (gone()) return const Err(DeniedFailure());
      return Err(
        NetworkFailure.localized((s) => s.failEncryptionSetup, retryable: true),
      );
    }
    if (!held) return const Ok(null);
    // The server's own refusal of plain text: the queue puts the text back into the typing box.
    return Err(NetworkFailure.localized((s) => s.failServer));
  }

  /// Every answer of [lock] and [lockReaction] leaves here: another member may have signed in during any wait of [_roads].
  Future<Result<QueuedCiphertext?>> _seal({
    required String conversationId,
    required String messageId,
    required String Function() envelope,
    bool queued = false,
  }) async {
    final me = _ref.read(currentUserIdProvider);
    final answer = await _roads(
      conversationId: conversationId,
      messageId: messageId,
      envelope: envelope,
      queued: queued,
    );
    final same = _ref.mounted && _ref.read(currentUserIdProvider) == me;
    return same ? answer : const Err(DeniedFailure());
  }

  /// The shared body of [lock] and [lockReaction]: [envelope] builds the JSON that is locked.
  Future<Result<QueuedCiphertext?>> _roads({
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
    // A chat he locked in was private; the account is checked again after the write.
    Future<Result<QueuedCiphertext?>> sealed(QueuedCiphertext value) async {
      await _markPrivate(conversationId);
      return gone() ? const Err(DeniedFailure()) : Ok(value);
    }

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
      if (saved != null) return sealed(saved);
    }
    var peerResult = await _peerOf(conversationId);
    if (gone()) return const Err(DeniedFailure());
    if (peerResult case Ok(value: null)) {
      final plain = await _plain(conversationId, gone);
      if (plain case Err(failure: NetworkFailure(retryable: false))) {
        // A chat that was one-to-one now reads as something else: the list is read again once, so a wrong answer does not stay.
        await _ref.read(conversationListProvider.notifier).reloadQuietly();
        if (gone()) return const Err(DeniedFailure());
        peerResult = await _peerOf(conversationId);
        if (gone()) return const Err(DeniedFailure());
      }
      if (peerResult case Ok(value: null)) return plain;
    }
    final String peer;
    switch (peerResult) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        // Never null here: that answer returned above.
        peer = value!;
    }
    final keys = _ref.read(keyDirectoryControllerProvider.notifier);
    final identity = await keys.identityVerified(peer);
    if (gone()) return const Err(DeniedFailure());
    final ClaimedKeys known;
    switch (identity) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        final plain = await _plain(conversationId, gone);
        // A one-to-one chat off the list never sends plain: no keys there is a refusal, mark or no mark.
        final listed =
            !gone() &&
            (_ref
                    .read(conversationListProvider)
                    .value
                    ?.any((c) => c.id == conversationId) ??
                false);
        return plain is Ok && !listed ? const Err(DeniedFailure()) : plain;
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
      if (gone()) return const Err(DeniedFailure());
    }
    switch (locked) {
      case Ok(:final value):
        return sealed(QueuedCiphertext(value.ciphertext, value.olmType));
      case Err(:final failure):
        return Err(failure);
    }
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

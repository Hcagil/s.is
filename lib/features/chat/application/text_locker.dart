import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../crypto/application/key_directory_controller.dart';
import '../../crypto/domain/group_engine.dart';
import '../../crypto/domain/key_directory.dart';
import '../../crypto/domain/security_code_store.dart';
import '../../crypto/domain/session_engine.dart';
import '../domain/chat_repository.dart';
import '../domain/conversation.dart';
import '../domain/encrypted_message_repository.dart';
import '../domain/link_preview.dart';
import '../domain/message_envelope.dart';
import '../domain/message_opener.dart';
import '../domain/poll_ballot.dart';
import '../domain/reaction_envelope.dart';
import '../domain/send_queue_store.dart';
import 'chat_controllers.dart';
import 'group_locker.dart';
import 'message_opener.dart';
import 'security_code_controller.dart';

/// The server side of locked texts; null until main wires it (tests, unwired builds): texts then go plain.
final encryptedMessageRepositoryProvider =
    Provider<EncryptedMessageRepository?>((_) => null);

/// The saved ciphertext of queued sends; null until main wires it.
final queuedCiphertextsProvider = Provider<QueuedCiphertexts?>((_) => null);

/// Decides whether a text is locked and locks it. See [TextLocker.lock].
final textLockerProvider = Provider<TextLocker>(TextLocker.new);

/// Sends [locked] with [send]. When the server says that its group keys are out of date, [again] locks it anew and that is sent.
Future<Result<T>> sendWithFreshKeys<T>(
  QueuedCiphertext locked, {
  required Future<Result<T>> Function(QueuedCiphertext locked) send,
  required Future<Result<QueuedCiphertext?>> Function(
    GroupKeysStaleFailure after,
  )
  again,
}) async {
  var now = locked;
  // A second and third time: somebody may join while this runs.
  for (var tries = 1; ; tries++) {
    final sent = await send(now);
    if (sent case Err(failure: final GroupKeysStaleFailure stale)
        when tries < 4) {
      switch (await again(stale)) {
        case Err(:final failure):
          return Err(failure);
        case Ok(value: null):
          return const Err(DeniedFailure());
        case Ok(:final value?):
          now = value;
      }
    } else {
      return sent;
    }
  }
}

/// Who a message is locked for: the one other member of a private chat, or a group of people.
typedef _Readers = ({String? peer, bool group});

/// Decides whether a text leaves the phone locked, and locks it.
class TextLocker {
  TextLocker(this._ref);

  final Ref _ref;

  /// [_listed], held against what this phone remembers of the chat: once locked it is never one that is not, and a private chat never becomes a group or a group a private chat, whatever the server's list says. A memory that cannot be read waits.
  Future<Result<_Readers>> _readersOf(
    String conversationId,
    bool Function() gone,
  ) async {
    for (var again = false; ; again = true) {
      final listed = await _listed(conversationId);
      if (gone()) return const Err(DeniedFailure());
      if (listed is! Ok<_Readers>) return listed;
      final memory = _ref.read(cipherChatMemoryProvider);
      if (memory == null) return listed;
      final to = listed.value;
      final ({bool any, bool group}) held;
      try {
        held = await _held(conversationId, memory);
      } catch (_) {
        return _memoryBusy;
      }
      if (gone()) return const Err(DeniedFailure());
      if (!held.any) return listed;
      if (held.group ? to.group : to.peer != null) {
        final other = await _isWith(conversationId, to.peer);
        return gone() ? const Err(DeniedFailure()) : other ?? listed;
      }
      if (again) return const Err(PeerKeysMissingFailure());
      // A chat that was locked now reads as something else: the list is read again once, so a wrong answer does not stay.
      await _ref.read(conversationListProvider.notifier).reloadQuietly();
      if (gone()) return const Err(DeniedFailure());
    }
  }

  static Err<Never> get _memoryBusy => Err(
    NetworkFailure.localized((s) => s.failEncryptionSetup, retryable: true),
  );

  /// Whether [conversationId] ever held a locked message on this phone ([any]), and whether it did as a group. Throws when that cannot be read.
  Future<({bool any, bool group})> _held(
    String conversationId,
    CipherChatMemory memory,
  ) async {
    final slot = groupHeldSlot(conversationId);
    final Object opener = _ref.read(messageOpenerProvider);
    bool unwritten(String id) =>
        opener is UnwrittenMarks && opener.unwritten(id);
    // The opener is asked before and after the store: a mark written during the wait leaves it.
    final before = (any: unwritten(conversationId), group: unwritten(slot));
    // The group mark is written first and read last: a group's first locked message coming in now is never taken for a private chat.
    final any = await memory.heldSince(conversationId) != null;
    final group = await memory.heldSince(slot) != null;
    final asGroup = before.group || group || unwritten(slot);
    return (
      any: asGroup || before.any || any || unwritten(conversationId),
      group: asGroup,
    );
  }

  /// The failure when the private chat [conversationId] is known to be with someone other than [peer]; null when it is not.
  Future<Err<_Readers>?> _isWith(
    String conversationId,
    String? peer, {
    bool remember = false,
  }) async {
    final Object? memory = _ref.read(cipherChatMemoryProvider);
    if (peer == null || memory is! ChatPartnerMemory) return null;
    return switch (await memory.isWith(
      conversationId,
      peer,
      remember: remember,
    )) {
      Ok(value: true) => null,
      Ok() => const Err(PeerKeysMissingFailure()),
      Err(:final failure) => Err(failure),
    };
  }

  /// The one other member of a direct human chat [conversationId], or that it is a group; neither for the system chat and an admin chat; Err when the chat is not in the list, even after one re-read (a chat just started may not be in it yet), and the server does not name its other member.
  Future<Result<_Readers>> _listed(String conversationId) async {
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
        if (c.isSystem || c.isAdminChat) {
          return const Ok((peer: null, group: false));
        }
        if (c.title != null) return const Ok((peer: null, group: true));
        final other = c.other;
        return other == null
            ? const Err(DeniedFailure())
            : Ok((peer: other.userId, group: false));
      }
    }
    // A chat deleted while a message waits is off the list: the server names the other member.
    if (_ref.read(chatRepositoryProvider) case final DirectPeerRepository r) {
      return switch (await r.directPeer(conversationId)) {
        Ok(:final value) => Ok((peer: value, group: false)),
        Err(:final failure) => Err(failure),
      };
    }
    return const Err(DeniedFailure());
  }

  bool _onList(String conversationId) =>
      _ref
          .read(conversationListProvider)
          .value
          ?.any((c) => c.id == conversationId) ??
      false;

  /// False: a chat whose messages are never locked (a system, admin or bot chat, a group that is not locked, or locking is not wired), so a send there needs nothing from here. True says only that it may be locked: [lock] decides.
  Future<Result<bool>> mayLock(String conversationId) async {
    if (_ref.read(sessionEngineProvider) == null) return const Ok(false);
    final me = _ref.read(currentUserIdProvider);
    bool gone() => !_ref.mounted || _ref.read(currentUserIdProvider) != me;
    return switch (await _readersOf(conversationId, gone)) {
      Ok(value: (peer: _, group: true)) =>
        await _ref.read(groupLockerProvider).locks(conversationId),
      Ok(:final value) => Ok(value.peer != null),
      Err(:final failure) => Err(failure),
    };
  }

  /// Ok(null): send the text plain (a system or admin chat, a group that is not locked, a bot, a person with no published keys whose chat never held a locked text, or locking is not wired). Ok(locked): send this ciphertext (the envelope of [messageId], [text] and [card] locked for the other member). Err: do NOT send at all (never fall back to plain): keys that fail their signature check, a locked chat whose member has no keys now (PeerKeysMissingFailure), a verified member with new keys (PeerKeysChangedFailure), no secure session, a store error, offline.
  /// [queued] true: the send_queue row [messageId] of the member exists; a ciphertext already saved on it by an earlier attempt is returned as it is (a retry sends the same bytes) and a new one is saved on the row in the same transaction as the session. false (a forward): nothing is stored. [kept] is a ciphertext the caller holds in memory instead of a row. One that was locked for a phone the other member no longer has is locked anew. [after] is the server's refusal of an earlier ciphertext: it is not used again.
  Future<Result<QueuedCiphertext?>> lock({
    required String conversationId,
    required String messageId,
    required String text,
    LinkPreview? card,
    bool queued = false,
    QueuedCiphertext? kept,
    GroupKeysStaleFailure? after,
  }) => lockContent(
    conversationId: conversationId,
    messageId: messageId,
    content: LockedContent(text: text, card: card),
    queued: queued,
    kept: kept,
    after: after,
  );

  /// [lock] for any kind of message; [edit] is when this version of an edited one was written, see [LockedContent.edit]. Anything but a text also needs the other phone's app to know every kind: an older one could open it once, not show it, and lose it for good, so it is not sent (PeerAppOldFailure).
  Future<Result<QueuedCiphertext?>> lockContent({
    required String conversationId,
    required String messageId,
    required LockedContent content,
    int edit = 0,
    bool queued = false,
    QueuedCiphertext? kept,
    GroupKeysStaleFailure? after,
  }) => _seal(
    conversationId: conversationId,
    messageId: messageId,
    queued: queued,
    kept: kept,
    after: after,
    level: content.rich ? lockLevelEveryKind : lockLevelTexts,
    envelope: () =>
        encodeContent(messageId, content, chat: conversationId, edit: edit),
  );

  /// Every answer leaves here: another member may have signed in during any wait of [_roads].
  Future<Result<QueuedCiphertext?>> _seal({
    required String conversationId,
    required String messageId,
    required String Function() envelope,
    bool queued = false,
    QueuedCiphertext? kept,
    GroupKeysStaleFailure? after,
    int level = lockLevelTexts,
  }) async {
    final me = _ref.read(currentUserIdProvider);
    final answer = await _roads(
      conversationId: conversationId,
      messageId: messageId,
      envelope: envelope,
      queued: queued,
      kept: kept,
      after: after,
      level: level,
    );
    final same = _ref.mounted && _ref.read(currentUserIdProvider) == me;
    return same ? answer : const Err(DeniedFailure());
  }

  /// The shared body of every lock: [envelope] builds the JSON that is locked.
  Future<Result<QueuedCiphertext?>> _roads({
    required String conversationId,
    required String messageId,
    required String Function() envelope,
    bool queued = false,
    QueuedCiphertext? kept,
    GroupKeysStaleFailure? after,
    int level = lockLevelTexts,
  }) async {
    final engine = _ref.read(sessionEngineProvider);
    if (engine == null) return const Ok(null);
    final me = _ref.read(currentUserIdProvider);
    if (me == null) return const Err(DeniedFailure());
    // somebody else signed in during one of the waits below: their keys must not be touched.
    bool gone() => !_ref.mounted || _ref.read(currentUserIdProvider) != me;
    // From now on nothing readable goes there, whatever the server lists it as. The account is checked again after the write.
    Future<Result<QueuedCiphertext?>> sealed(
      QueuedCiphertext value, {
      bool group = false,
    }) async {
      await markPrivate(
        conversationId,
        _ref.read(cipherChatMemoryProvider),
        phoneStoreOf(_ref),
        group: group,
      );
      return gone() ? const Err(DeniedFailure()) : Ok(value);
    }

    // Bytes saved by an earlier attempt: wherever the chat cannot be looked up, or reads as one that is not locked, the same bytes go out again.
    var saved = after == null ? kept : null;
    if (saved == null && queued && after == null) {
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
    }
    if (saved != null && saved.olmType == groupOlmType) {
      return sealed(saved, group: true);
    }
    final readers = await _readersOf(conversationId, gone);
    if (gone()) return const Err(DeniedFailure());
    final _Readers to;
    switch (readers) {
      case Err(:final failure):
        return saved == null ? Err(failure) : sealed(saved);
      case Ok(:final value):
        to = value;
    }
    if (to.peer == null && !to.group) {
      return saved == null ? const Ok(null) : sealed(saved);
    }
    if (to.group) {
      // Locked for one person: this reads as a group only now.
      if (saved != null) return sealed(saved);
      final groups = _ref.read(groupLockerProvider);
      if (after != null) groups.stale(conversationId);
      return groups.seal(
        conversationId: conversationId,
        messageId: messageId,
        envelope: envelope,
        queued: queued,
        refused: after != null,
        renew: after?.renew ?? false,
      );
    }
    final peer = to.peer!;
    final keys = _ref.read(keyDirectoryControllerProvider.notifier);
    final identity = await keys.identityVerified(peer);
    if (gone()) return const Err(DeniedFailure());
    final ClaimedKeys known;
    switch (identity) {
      case Err(failure: NetworkFailure(retryable: true)) when saved != null:
        return sealed(saved);
      case Err(:final failure):
        return Err(failure);
      case Ok(value: null):
        if (saved != null) return sealed(saved);
        // The server's word alone never opens a locked chat.
        final ever = await _everLocked(engine, peer, conversationId);
        if (gone()) return const Err(DeniedFailure());
        return switch (ever) {
          Err(:final failure) => Err(failure),
          Ok(value: true) => const Err(PeerKeysMissingFailure()),
          // A one-to-one chat off the list never sends plain: no keys there is a refusal, mark or no mark.
          Ok() when !_onList(conversationId) => const Err(DeniedFailure()),
          Ok() => const Ok(null),
        };
      case Ok(:final value?):
        known = value;
    }
    final guard = _ref.read(sendGuardProvider);
    if (guard != null) {
      final may = await guard.mayLockFor(
        peer,
        VerifiedKeys(curve25519: known.identityKey, ed25519: known.signingKey),
      );
      if (gone()) return const Err(DeniedFailure());
      switch (may) {
        case Err(:final failure):
          return Err(failure);
        case Ok(value: false):
          _ref.invalidate(keyChangeProvider(peer));
          _ref.invalidate(securityCodeProvider(peer));
          return const Err(PeerKeysChangedFailure());
        case Ok():
      }
    }
    if (known.lockLevel < level) return const Err(PeerAppOldFailure());
    // Only that phone can open it: for a new one it is locked again.
    if (saved != null &&
        (saved.lockedFor == null || saved.lockedFor == known.identityKey)) {
      return sealed(saved);
    }
    final other = await _isWith(conversationId, peer, remember: true);
    if (gone()) return const Err(DeniedFailure());
    if (other != null) return Err(other.failure);
    final locked = await _lockWith(
      engine,
      peer,
      known,
      envelope(),
      queue: queued ? QueueTarget(me, messageId) : null,
      gone: gone,
    );
    return switch (locked) {
      Ok(:final value) => await sealed(
        QueuedCiphertext(
          value.ciphertext,
          value.olmType,
          lockedFor: known.identityKey,
          earlier: saved?.ciphertext,
        ),
      ),
      Err(:final failure) => Err(failure),
    };
  }

  /// Locks [text] for the one phone of [peer] whose already checked keys are [known]; [fresh] opens a new session for it first.
  Future<Result<LockedText>> lockForPhone(
    String peer,
    ClaimedKeys known,
    String text, {
    bool fresh = false,
  }) async {
    final engine = _ref.read(sessionEngineProvider);
    final me = _ref.read(currentUserIdProvider);
    if (engine == null || me == null) return const Err(DeniedFailure());
    return _lockWith(
      engine,
      peer,
      known,
      text,
      fresh: fresh,
      gone: () => !_ref.mounted || _ref.read(currentUserIdProvider) != me,
    );
  }

  Future<Result<LockedText>> _lockWith(
    SessionEngine engine,
    String peer,
    ClaimedKeys known,
    String text, {
    QueueTarget? queue,
    bool fresh = false,
    required bool Function() gone,
  }) async {
    final keys = _ref.read(keyDirectoryControllerProvider.notifier);
    var locked = fresh
        ? const Err<LockedText>(SessionPendingFailure())
        : await engine.encrypt(
            peer,
            text,
            peerIdentityKey: known.identityKey,
            queue: queue,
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
      final ClaimedKeys device;
      switch (claimed) {
        case Err(:final failure):
          return Err(failure);
        case Ok(value: null):
          return const Err(SessionPendingFailure());
        case Ok(:final value?):
          device = value;
      }
      if (device.identityKey != known.identityKey) {
        return const Err(DeviceKeysFailure());
      }
      // createOutbound drops the peer's old sessions: texts still waiting for them open first.
      try {
        await _ref.read(messageOpenerProvider).openWaiting(peer);
      } catch (_) {}
      if (gone()) return const Err(DeniedFailure());
      final opened = await engine.createOutbound(peer, device);
      if (gone()) return const Err(DeniedFailure());
      if (opened case Err(:final failure)) return Err(failure);
      locked = await engine.encrypt(
        peer,
        text,
        peerIdentityKey: known.identityKey,
        queue: queue,
      );
      if (gone()) return const Err(DeniedFailure());
    }
    return locked;
  }

  Future<Result<bool>> _everLocked(
    SessionEngine engine,
    String peer,
    String conversationId,
  ) async {
    final Object opener = _ref.read(messageOpenerProvider);
    bool unwritten() =>
        opener is UnwrittenMarks && opener.unwritten(conversationId);
    final before = unwritten();
    try {
      final memory = _ref.read(cipherChatMemoryProvider);
      if (await memory?.heldSince(conversationId) != null) {
        return const Ok(true);
      }
    } catch (_) {
      return _memoryBusy;
    }
    if (before || unwritten()) return const Ok(true);
    final guard = _ref.read(sendGuardProvider);
    if (guard != null) return guard.everLocked(peer, conversationId);
    return Ok(await engine.hasSession(peer));
  }

  /// Locks the emoji of the caller's reaction on [messageId] for the other member of the direct chat [conversationId] (envelope: encodeReactionEnvelope, bound to the message and to the caller). Same answers as [lock] (Ok(null): the chat takes a plain reaction, never one that held a locked text; Err: do NOT send, never a fallback to plain) but nothing is queued.
  Future<Result<QueuedCiphertext?>> lockReaction({
    required String conversationId,
    required String messageId,
    required String emoji,
    GroupKeysStaleFailure? after,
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
      after: after,
      envelope: () => encodeReactionEnvelope(
        messageId: messageId,
        userId: me,
        emoji: emoji,
      ),
    );
  }

  /// Locks the caller's [ballot] on a locked poll of [conversationId] for whoever reads the chat (envelope: encodePollBallot). Same answers as [lock]; an app too old for locked polls gets none (PeerAppOldFailure).
  Future<Result<QueuedCiphertext?>> lockBallot({
    required String conversationId,
    required PollBallot ballot,
    GroupKeysStaleFailure? after,
  }) => _seal(
    conversationId: conversationId,
    messageId: ballot.messageId,
    after: after,
    level: lockLevelEveryKind,
    envelope: () => encodePollBallot(ballot),
  );
}

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import '../domain/attachment.dart';
import '../domain/draft_store.dart';
import '../domain/file_attachment.dart';
import '../domain/link_preview.dart';
import '../domain/locked_files.dart';
import '../domain/message.dart';
import '../domain/message_store.dart' show StoreWriteException;
import '../domain/send_queue_store.dart';
import '../domain/shared_location.dart';
import '../domain/video.dart';
import 'chat_controllers.dart';
import 'group_locker.dart';
import 'locked_sender.dart';
import 'send_limits.dart';
import 'store_write.dart';
import 'text_locker.dart';

/// One conversation's composer state kept while it is off screen: the typed
/// text and who it replies to, if anyone. Kept in the encrypted on-phone
/// store (see [DraftsController]); a failure notice is never kept. Edit mode is
/// never a draft (see message_screen.dart's `_ComposerState`): its text lives
/// only in the text field while editing, never here.
final class Draft {
  const Draft({this.text = '', this.replyTo, this.failure});

  final String text;
  final Message? replyTo;

  /// A failed send's reason, waiting to be shown once -- see
  /// [DraftsController.consumeFailure]. Never re-shown once consumed, even
  /// though the rest of the draft (text, reply target) lives on.
  final Failure? failure;

  bool get isEmpty => text.isEmpty && replyTo == null && failure == null;
}

/// Where unsent text is kept on the phone. Overridden in main.dart; unset in
/// most tests, then drafts stay in memory only.
final draftStoreProvider = Provider<DraftStore>(
  (_) => throw UnimplementedError('override in main'),
);

/// Every conversation's draft, keyed by id. Kept in the encrypted on-phone
/// store (see [draftStoreProvider]), so it survives the app being closed, and
/// gone at sign-out with that store; cleared for a new account, like every
/// other per-account state here.
final draftsProvider = NotifierProvider<DraftsController, Map<String, Draft>>(
  DraftsController.new,
);

class DraftsController extends Notifier<Map<String, Draft>> {
  /// Short wait after the last key before the text is written.
  static const _pause = Duration(milliseconds: 500);

  String? _owner;
  final _timers = <String, Timer>{};

  /// Chats whose memory is the truth: their saved row is read or superseded.
  final _known = <String>{};
  final _reading = <String, Future<void>>{};

  /// Raised by [forget]: work waiting for a removed chat's row is dropped.
  final _forgotten = <String, int>{};

  /// Unread chats whose memory holds refused text, which stays in front.
  final _front = <String>{};

  /// Sent texts whose queue row is not saved yet, per chat, by message id: they stay in the saved draft.
  final _unsaved = <String, Map<String, String>>{};

  /// Whether the last write of each chat succeeded.
  final _result = <String, Future<bool>>{};

  /// Chats whose last write failed; tried again with a growing pause.
  final _failed = <String>{};
  Timer? _retry;
  Duration _retryPause = const Duration(seconds: 2);

  /// Set by the app widget: a failed write is then tried again by itself while
  /// the app is in front.
  bool retriesByItself = false;

  /// One chain, so an older write never lands after a newer removal.
  Future<void> _writes = Future.value();

  DraftStore? get _store {
    if (_owner == null) return null;
    try {
      return ref.read(draftStoreProvider);
    } catch (_) {
      return null;
    }
  }

  @override
  Map<String, Draft> build() {
    _owner = ref.watch(currentUserIdProvider);
    _known.clear();
    _reading.clear();
    _forgotten.clear();
    _front.clear();
    _unsaved.clear();
    _result.clear();
    _failed.clear();
    _retryPause = const Duration(seconds: 2);
    // A write still waiting when the account changes or signs out never lands.
    ref.onDispose(() {
      for (final timer in _timers.values) {
        timer.cancel();
      }
      _timers.clear();
      _retry?.cancel();
      _retry = null;
    });
    return const {};
  }

  /// Reads [conversationId]'s saved draft once, before its memory is used.
  Future<void> open(String conversationId) {
    if (_store == null || _known.contains(conversationId)) {
      return Future.value();
    }
    return _reading[conversationId] ??= _read(conversationId);
  }

  Future<void> _read(String id) async {
    final owner = _owner!;
    final StoredDraft? row;
    try {
      row = await _store!.load(owner, id);
    } catch (_) {
      // A failed read is not "nothing saved": unread, tried again.
      _reading.remove(id);
      return;
    }
    // A change made meanwhile wins.
    if (!ref.mounted || _owner != owner || !_known.add(id)) return;
    // What was typed or chosen while the row was being read goes behind it.
    final typed = state[id];
    final front = _front.remove(id);
    if (row == null) {
      if (typed != null) _schedule(id);
      return;
    }
    final kept = typed?.text ?? '';
    final text = (front ? [kept, row.text] : [row.text, kept])
        .where((part) => part.isNotEmpty)
        .join('\n');
    state = {
      ...state,
      id: Draft(
        text: text,
        replyTo: typed?.replyTo ?? row.replyTo,
        failure: typed?.failure,
      ),
    };
    // Not at once: a refused text waiting for this read goes into the same write.
    if (typed != null) _schedule(id);
  }

  bool _unread(String id) => _store != null && !_known.contains(id);

  /// Runs [action] once [id]'s saved draft is read, unless this notifier is
  /// gone or the account changed meanwhile.
  void _afterRead(String id, void Function() action) {
    final owner = _owner;
    final forgotten = _forgotten[id];
    unawaited(
      open(id).then((_) {
        if (ref.mounted && _owner == owner && _forgotten[id] == forgotten) {
          action();
        }
      }),
    );
  }

  void _schedule(String id) {
    if (_store == null) return;
    _timers[id]?.cancel();
    _timers[id] = Timer(_pause, () => _write(id));
  }

  /// Saves [id]'s draft as it is now; an empty one removes the row.
  void _write(String id) {
    _timers.remove(id)?.cancel();
    final store = _store;
    final owner = _owner;
    if (store == null || owner == null) return;
    // Never over a saved row that was not read.
    if (_unread(id)) return;
    final draft = state[id];
    // Refused texts still held for this chat: this write replaces them.
    final queue = ref.exists(sendQueueProvider)
        ? ref.read(sendQueueProvider.notifier)
        : null;
    final held = queue?.heldIds(id) ?? const <String>{};
    final next = _writes.then((_) async {
      if (!ref.mounted || ref.read(currentUserIdProvider) != owner) return;
      final text = [
        ...?_unsaved[id]?.values,
        draft?.text ?? '',
      ].where((part) => part.isNotEmpty).join('\n');
      await store.save(owner, id, text, draft?.replyTo?.id);
    });
    _result[id] = next.then<bool>((_) => true, onError: (Object _) => false);
    storeWrite(next);
    next.then(
      (_) {
        _failed.remove(id);
        if (_failed.isEmpty) {
          _retry?.cancel();
          _retry = null;
          _retryPause = const Duration(seconds: 2);
        }
      },
      onError: (Object _) {
        if (!ref.mounted || ref.read(currentUserIdProvider) != owner) return;
        _failed.add(id);
        if (retriesByItself && ref.read(appVisibleProvider)) {
          _retry ??= Timer(_retryPause, _retryFailed);
        }
      },
    );
    if (held.isNotEmpty) {
      next.then((_) => queue!.release(held), onError: (Object _) {});
    }
    _writes = next.catchError((Object _) {});
  }

  /// Completes with true when [id]'s text is on the phone; null when nothing
  /// is kept on the phone.
  Future<bool>? written(String id) => _store == null
      ? null
      : (_reading[id] ?? Future<void>.value()).then(
          (_) => _unread(id)
              ? Future<bool>.value(false)
              : (_result[id] ?? Future<bool>.value(true)),
        );

  /// For a chat that was removed: its text and row go, and work still waiting
  /// for its row is dropped.
  void forget(String id) {
    _forgotten[id] = (_forgotten[id] ?? 0) + 1;
    _front.remove(id);
    _unsaved.remove(id);
    final gone = _known.contains(id) && !state.containsKey(id);
    _known.add(id);
    if (state.containsKey(id)) state = {...state}..remove(id);
    if (!gone) _write(id);
  }

  /// Writes every waiting draft at once; called when the app goes to the
  /// background.
  void flush() {
    _retry?.cancel();
    _retry = null;
    _retryPause = const Duration(seconds: 2);
    for (final id in {..._timers.keys, ..._failed}) {
      _write(id);
    }
  }

  void _retryFailed() {
    _retry = null;
    _retryPause *= 2;
    const longest = Duration(seconds: 60);
    if (_retryPause > longest) _retryPause = longest;
    for (final id in _failed.toList()) {
      _write(id);
    }
  }

  Draft draftFor(String conversationId) =>
      state[conversationId] ?? const Draft();

  /// The composer's live text changed; the reply target is unaffected.
  void setText(String conversationId, String text) {
    final current = draftFor(conversationId);
    _apply(
      conversationId,
      Draft(text: text, replyTo: current.replyTo, failure: current.failure),
    );
  }

  /// The composer's reply target changed (started or cleared); the text is
  /// unaffected.
  void setReply(String conversationId, Message? replyTo) {
    // A send into a chat never opened must not remove its saved text.
    if (replyTo == null && _unread(conversationId)) {
      _afterRead(conversationId, () {
        if (!_unread(conversationId)) setReply(conversationId, replyTo);
      });
      return;
    }
    final current = draftFor(conversationId);
    _apply(
      conversationId,
      Draft(text: current.text, replyTo: replyTo, failure: current.failure),
    );
  }

  /// Ends the draft outright: sending, or the box emptied with nothing left
  /// to reply to.
  void clear(String conversationId) {
    // Sent before the saved row was read: the sent text goes, the saved one
    // still arrives.
    if (_unread(conversationId)) {
      _front.remove(conversationId);
      if (state.containsKey(conversationId)) {
        state = {...state}..remove(conversationId);
      }
      unawaited(open(conversationId));
      return;
    }
    final gone =
        _known.contains(conversationId) && !state.containsKey(conversationId);
    _known.add(conversationId);
    if (state.containsKey(conversationId)) {
      state = {...state}..remove(conversationId);
    }
    // At once, and also for a chat never opened.
    if (!gone || _unsaved.containsKey(conversationId)) _write(conversationId);
  }

  /// The message [messageId] with [body] was sent from the box of [conversationId]: the box is emptied ([keepText]: left as it is) and the saved draft holds the text until [landed].
  void sending(
    String conversationId,
    String messageId,
    String body, {
    bool keepText = false,
  }) {
    (_unsaved[conversationId] ??= {})[messageId] = body;
    final unread = _unread(conversationId);
    if (!keepText) clear(conversationId);
    // An unread row is joined first, so this write does not replace it.
    if (unread) {
      _afterRead(conversationId, () => _write(conversationId));
    } else if (keepText) {
      _write(conversationId);
    }
  }

  /// The row of [messageId] is saved (or dropped for good): the draft forgets its text.
  void landed(String conversationId, String messageId) {
    final chat = _unsaved[conversationId];
    if (chat?.remove(messageId) == null) return;
    if (chat!.isEmpty) _unsaved.remove(conversationId);
    if (!_unread(conversationId)) _write(conversationId);
  }

  /// A failed send's unsent [bodies] (typed order) go back in front of
  /// whatever is already drafted, joined with a newline; the reply target is
  /// restored only when the draft has none of its own; [failure] is stashed
  /// to show once -- at once if this conversation's composer is already
  /// open, or the next time it opens.
  ///
  /// With [after] (texts an earlier call of the same run put in front) they
  /// go behind those while they are still there. Without a [failure] no new
  /// notice is shown.
  void restoreFailure(
    String conversationId,
    List<String> bodies,
    Message? replyTo,
    Failure? failure, {
    String after = '',
  }) {
    // The refused texts go in front of the saved typed text, not over it.
    if (_unread(conversationId)) {
      _afterRead(
        conversationId,
        () => _putBack(conversationId, bodies, replyTo, failure, after: after),
      );
      return;
    }
    _putBack(conversationId, bodies, replyTo, failure, after: after);
  }

  void _putBack(
    String conversationId,
    List<String> bodies,
    Message? replyTo,
    Failure? failure, {
    String after = '',
  }) {
    final current = draftFor(conversationId);
    final own = current.text;
    final behind =
        after.isNotEmpty && (own == after || own.startsWith('$after\n'));
    final rest = !behind
        ? own
        : own == after
        ? ''
        : own.substring(after.length + 1);
    final text = [
      if (behind) after,
      bodies.join('\n'),
      rest,
    ].where((part) => part.isNotEmpty).join('\n');
    _apply(
      conversationId,
      Draft(
        text: text,
        replyTo: current.replyTo ?? replyTo,
        failure: failure ?? current.failure,
      ),
      now: true,
    );
    // The row could not be read: this stays in front when it can be.
    if (_unread(conversationId)) {
      _front.add(conversationId);
      _result.remove(conversationId);
    }
  }

  /// Removes and returns [conversationId]'s pending failure, if any -- so
  /// the composer shows the notice exactly once.
  Failure? consumeFailure(String conversationId) {
    final current = state[conversationId];
    if (current?.failure == null) return null;
    _apply(
      conversationId,
      Draft(text: current!.text, replyTo: current.replyTo),
    );
    return current.failure;
  }

  void _apply(String conversationId, Draft draft, {bool now = false}) {
    // Before the saved row is read only memory changes: [_read] joins the two.
    if (_unread(conversationId)) {
      state = draft.isEmpty
          ? ({...state}..remove(conversationId))
          : {...state, conversationId: draft};
      unawaited(open(conversationId));
      return;
    }
    if (draft.isEmpty) {
      clear(conversationId);
      return;
    }
    _known.add(conversationId);
    state = {...state, conversationId: draft};
    now ? _write(conversationId) : _schedule(conversationId);
  }
}

/// One send not yet stored: the pending bubble shown for it, the body and
/// reply target exactly as typed (for [SendQueueController._drain] to retry or
/// hand back to the draft). A file send carries the picked [file] and an empty
/// body; a video send carries the [video] still to be shrunk, which the drain
/// replaces by the shrunk [file]; a location send carries the [location] and
/// an empty body. A photo send carries the [photo] (its bytes kept in a file)
/// and the caption as body. A send brought back after the app was killed has no
/// [replyTo] message, only the id inside [message].
class _QueuedSend {
  _QueuedSend({
    required this.message,
    required this.body,
    required this.replyTo,
    this.onSent,
    this.file,
    this.video,
    this.photo,
    this.location,
    this.stickerId,
    this.albumId,
    this.preview,
  });

  final Message message;
  final String body;
  final Message? replyTo;
  final void Function()? onSent;
  PickedFile? file;
  VideoSource? video;
  final QueuedPhoto? photo;
  final SharedLocation? location;

  /// A sticker send: the sticker's id.
  final String? stickerId;

  /// An album-card send: the own album's id (its name is the message body).
  final String? albumId;

  /// A text send's link card with its picture, read before sending.
  final LinkPreviewDraft? preview;

  /// Tries the server failed (5xx); from [SendLimits.triesBeforeAside] on this send has stepped aside.
  int faults = 0;

  /// Sent from the writing box and its row not saved yet.
  bool fromBox = false;

  /// Completes when the saved draft holds that text.
  Future<bool>? boxWritten;

  /// See [QueuedRecord.fileKey].
  String? fileKey;

  /// Locked while the line was unreadable: no row holds these bytes, so every retry sends them again from here.
  QueuedCiphertext? locked;
}

/// The sending of one chat. A new member, or leaving the chat, throws it
/// away, so a try still waiting for something sees that it is over (see
/// [SendQueueController._over]).
class _ChatRun {
  /// The run for [conversationId], made while [owner] was signed in.
  _ChatRun(this.conversationId, this.owner);

  /// The chat this run sends to.
  final String conversationId;

  /// Who was signed in when the run was made.
  final String? owner;

  /// Whether a drain of this chat is running.
  bool draining = false;

  /// Retries so far.
  int retries = 0;

  /// The pause before the next try.
  Timer? pause;

  /// A busy server is given its pause: a new message waits for it too.
  bool held = false;

  /// Cancels the pause and lets a new message go.
  void endPause() {
    pause?.cancel();
    pause = null;
    held = false;
  }
}

/// Pending text bubbles per conversation, oldest first -- for
/// [MessagesController] to show while a send is queued, in flight, or
/// retrying after a network failure, even across leaving and reopening the
/// conversation (see MessagesController.build and _onQueueChanged, which
/// listen to this independently of which conversation is on screen).
final sendQueueProvider =
    NotifierProvider<SendQueueController, Map<String, List<Message>>>(
      SendQueueController.new,
    );

/// One send queue per conversation, serialized in typed order within it,
/// independent across conversations -- a slow or offline chat A never
/// delays chat B, and a failure in A stops only A's queue. Lives
/// independently of any open [MessagesController]: enqueued sends keep
/// draining in the background whichever conversation (if any) is on screen.
class SendQueueController extends Notifier<Map<String, List<Message>>> {
  final _queues = <String, List<_QueuedSend>>{};

  /// Refused texts not yet safe in the draft: still saved with the queue.
  final _held = <_QueuedSend>[];

  /// The sending state of each chat; a new run replaces the old one.
  final _runs = <String, _ChatRun>{};

  /// True from [pauseForBackground] to [resumeForeground] -- while paused,
  /// [_drain] leaves a retryable failure queued without scheduling a new
  /// timer, so a send that fails just as the app backgrounds does not wake
  /// it later on its own; [resumeForeground] retries everything at once.
  bool _paused = false;

  /// One chain, so an older save never lands after a newer one.
  Future<void> _saves = Future.value();
  Timer? _saveRetry;

  /// The one write not yet started; later changes ride on it.
  Future<void>? _waiting;

  /// The waiting sends of the last attempted write.
  Set<String> _tried = {};
  int _saveFailures = 0;

  /// Raised by each rebuild: saves planned for an earlier account are dropped.
  int _generation = 0;

  /// Done once the saved queue is merged in: no save may replace it before.
  Completer<void> _loaded = Completer<void>();
  Timer? _loadRetry;

  /// Done once a text may be sent: the saved queue is read, or cannot be read for [_blindAfter].
  Completer<void> _open = Completer<void>();
  Timer? _blindTimer;
  static const _blindAfter = Duration(seconds: 10);

  /// Started by the first failed save; after [_blindAfter] without a success [_stuck] is set.
  Timer? _stuckTimer;
  bool _stuck = false;

  /// Chats left or deleted before the saved line was read: their old rows stay out.
  final _gone = <String>{};

  /// Kept files and videos no longer needed: deleted after the next save that
  /// succeeds, so the saved line never names a file that is gone.
  final _spent = <String>{};
  final _spentVideos = <VideoSource>{};

  @override
  Map<String, List<Message>> build() {
    final userId = ref.watch(currentUserIdProvider);
    // A new owner (or none: Denied, signed out) starts with nothing queued --
    // a revoked member's waiting sends are dropped, never retried.
    _queues.clear();
    _held.clear();
    _gone.clear();
    _spent.clear();
    _spentVideos.clear();
    _generation++;
    _saves = Future.value();
    _saveRetry?.cancel();
    _saveRetry = null;
    _saveFailures = 0;
    _waiting = null;
    _tried = {};
    _renewedAt = null;
    _loaded = Completer<void>();
    _loadRetry?.cancel();
    _loadRetry = null;
    _open = Completer<void>();
    _blindTimer?.cancel();
    _blindTimer = null;
    _stuckTimer?.cancel();
    _stuckTimer = null;
    _stuck = false;
    ref.onDispose(() {
      _saveRetry?.cancel();
      _loadRetry?.cancel();
      _blindTimer?.cancel();
      _stuckTimer?.cancel();
      for (final run in _runs.values) {
        run.endPause();
      }
      _runs.clear();
    });
    if (userId != null) {
      unawaited(_restore(userId));
    } else {
      _loaded.complete();
      _open.complete();
    }
    return const {};
  }

  String? get _me => switch (ref.read(sessionControllerProvider).value) {
    Allowed(:final member) => member.userId,
    _ => null,
  };

  /// Whether [run] must stop and touch nothing more: another person is signed in (or nobody), the chat was left, or the app is going away. Asked after every wait, because each one can be long enough for that.
  bool _over(_ChatRun run) =>
      !ref.mounted ||
      !identical(_runs[run.conversationId], run) ||
      _me != run.owner;

  /// Queues [body] for [conversationId] and returns the pending bubble at
  /// once. Clears the live reply target and that conversation's draft --
  /// a message just sent is no longer a draft -- and starts (or continues)
  /// draining that conversation's queue. [id] is the message id when the
  /// caller made it earlier (a notification Reply); a text already queued
  /// under that id is returned as is, never queued twice. [keepComposer] leaves
  /// the chat's unsent draft and live reply target alone (a notification Reply
  /// is not the text being typed there).
  Message enqueue(
    String conversationId, {
    required String body,
    Message? replyTo,
    LinkPreviewDraft? preview,
    String? id,
    bool keepComposer = false,
  }) {
    id ??= randomMessageId();
    final queued = (_queues[conversationId] ?? const <_QueuedSend>[])
        .where((q) => q.message.id == id)
        .firstOrNull;
    if (queued != null) return queued.message;
    final draft = preview == null
        ? null
        : preview.image == null
        ? LinkPreviewDraft(preview: preview.preview.withImagePath(null))
        : preview.withImagePath(linkImagePath(conversationId, id));
    final message = Message(
      id: id,
      conversationId: conversationId,
      senderId: _me ?? '',
      body: body.trim(),
      createdAt: DateTime.now(),
      sending: true,
      replyTo: replyTo?.id,
      linkPreview: draft?.preview,
    );
    final item = _QueuedSend(
      message: message,
      body: body,
      replyTo: replyTo,
      preview: draft,
    );
    _queues.putIfAbsent(conversationId, () => []).add(item);
    _publish(conversationId);
    if (!keepComposer) {
      ref.read(replyingToProvider.notifier).clear();
      final drafts = ref.read(draftsProvider.notifier);
      drafts.sending(conversationId, id, body);
      item.fromBox = true;
      item.boxWritten = drafts.written(conversationId);
    }
    _persist();
    unawaited(_drain(conversationId));
    return message;
  }

  /// The picture of a link card still waiting to be sent, found by its storage
  /// path; null when no queued send carries it.
  Uint8List? pendingLinkImage(String path) {
    for (final queue in _queues.values) {
      for (final item in queue) {
        if (item.preview?.preview.imagePath == path) return item.preview!.image;
      }
    }
    return null;
  }

  /// The refused texts of [conversationId] still saved with the queue.
  Set<String> heldIds(String conversationId) => {
    for (final i in _held)
      if (i.message.conversationId == conversationId) i.message.id,
  };

  /// A later draft write landed: the saved queue forgets [ids], so an edited
  /// or deleted refused text is never sent again.
  void release(Set<String> ids) {
    if (!ref.mounted) return;
    final before = _held.length;
    _held.removeWhere((i) => ids.contains(i.message.id));
    if (_held.length != before) _persist();
  }

  /// [conversationId] was left or deleted.
  void chatGone(String conversationId) {
    if (!_loaded.isCompleted) _gone.add(conversationId);
  }

  /// Drops everything queued for [conversationId] outright, and cancels any
  /// retry it was waiting on -- used when the member has left or been
  /// removed from it (see GroupController), never sent into a conversation
  /// they can no longer write to. Unlike a refused send ([_drain]'s own
  /// [Err] path), the bodies are not worth restoring to the draft: the
  /// conversation itself explains why, in its disabled write box. Returns
  /// whether anything was actually dropped, so the caller can decide
  /// whether "unsent messages were not sent" needs saying.
  bool dropForLeft(String conversationId) {
    chatGone(conversationId);
    final items = _queues.remove(conversationId);
    _runs.remove(conversationId)?.endPause();
    final held = _held.length;
    _held.removeWhere((i) => i.message.conversationId == conversationId);
    if (items == null || items.isEmpty) {
      if (_held.length != held) _persist();
      return false;
    }
    for (final i in items) {
      _forgetVideo(i);
      ref.read(draftsProvider.notifier).landed(conversationId, i.message.id);
    }
    _publish(conversationId);
    _persist();
    return true;
  }

  /// Queues [file] for [conversationId] like [enqueue] and returns the pending
  /// bubble at once (id = the file's own id). Unlike [enqueue] the typed draft
  /// text stays: only the reply target is spent.
  Message enqueueFile(
    String conversationId,
    PickedFile file, {
    Message? replyTo,
  }) {
    final message = Message(
      id: file.id,
      conversationId: conversationId,
      senderId: _me ?? '',
      body: '',
      createdAt: DateTime.now(),
      sending: true,
      replyTo: replyTo?.id,
      file: file.attached,
    );
    _queues
        .putIfAbsent(conversationId, () => [])
        .add(
          _QueuedSend(message: message, body: '', replyTo: replyTo, file: file),
        );
    _publish(conversationId);
    _persist();
    ref.read(replyingToProvider.notifier).clear();
    ref.read(draftsProvider.notifier).setReply(conversationId, null);
    unawaited(_drain(conversationId));
    return message;
  }

  /// Queues the place [location] for [conversationId] like [enqueueFile] and
  /// returns the pending bubble at once. The typed draft text stays; a place
  /// is never a reply.
  Message enqueueLocation(String conversationId, SharedLocation location) {
    final message = Message(
      id: randomMessageId(),
      conversationId: conversationId,
      senderId: _me ?? '',
      body: location.body,
      createdAt: DateTime.now(),
      sending: true,
      location: location,
    );
    _queues
        .putIfAbsent(conversationId, () => [])
        .add(
          _QueuedSend(
            message: message,
            body: '',
            replyTo: null,
            location: location,
          ),
        );
    _publish(conversationId);
    _persist();
    unawaited(_drain(conversationId));
    return message;
  }

  /// Queues the sticker [stickerId] for [conversationId] like [enqueueFile] and returns the pending bubble at once. The typed draft text stays; only the reply target is spent.
  Message enqueueSticker(
    String conversationId,
    String stickerId, {
    Message? replyTo,
  }) {
    final message = Message(
      id: randomMessageId(),
      conversationId: conversationId,
      senderId: _me ?? '',
      body: '',
      createdAt: DateTime.now(),
      sending: true,
      replyTo: replyTo?.id,
      stickerId: stickerId,
    );
    _queues
        .putIfAbsent(conversationId, () => [])
        .add(
          _QueuedSend(
            message: message,
            body: '',
            replyTo: replyTo,
            stickerId: stickerId,
          ),
        );
    _publish(conversationId);
    _persist();
    ref.read(replyingToProvider.notifier).clear();
    ref.read(draftsProvider.notifier).setReply(conversationId, null);
    unawaited(ref.read(stickerLibraryProvider.notifier).markUsed(stickerId));
    unawaited(_drain(conversationId));
    return message;
  }

  /// Queues a card for the member's own album [albumId] (called [albumName]) like [enqueueSticker]; an album card is never a reply.
  Message enqueueStickerAlbum(
    String conversationId,
    String albumId,
    String albumName,
  ) {
    final message = Message(
      id: randomMessageId(),
      conversationId: conversationId,
      senderId: _me ?? '',
      body: albumName,
      createdAt: DateTime.now(),
      sending: true,
      albumCard: true,
      albumId: albumId,
    );
    _queues
        .putIfAbsent(conversationId, () => [])
        .add(
          _QueuedSend(
            message: message,
            body: '',
            replyTo: null,
            albumId: albumId,
          ),
        );
    _publish(conversationId);
    _persist();
    unawaited(_drain(conversationId));
    return message;
  }

  void _publish(String conversationId) {
    final items = _queues[conversationId];
    final next = {...state};
    if (items == null || items.isEmpty) {
      next.remove(conversationId);
    } else {
      next[conversationId] = [for (final i in items) i.message];
    }
    state = next;
  }

  /// Queues a video like [enqueueFile]; it is shrunk first, then sent.
  Message enqueueVideo(
    String conversationId,
    VideoSource video, {
    Message? replyTo,
    bool keepComposer = false, // true: leave the chat's reply target alone
  }) {
    final message = Message(
      id: video.id,
      conversationId: conversationId,
      senderId: _me ?? '',
      body: '',
      createdAt: DateTime.now(),
      sending: true,
      replyTo: replyTo?.id,
      file: video.attached,
    );
    _queues
        .putIfAbsent(conversationId, () => [])
        .add(
          _QueuedSend(
            message: message,
            body: '',
            replyTo: replyTo,
            video: video,
          ),
        );
    _publish(conversationId);
    _persist();
    if (!keepComposer) {
      ref.read(replyingToProvider.notifier).clear();
      ref.read(draftsProvider.notifier).setReply(conversationId, null);
    }
    unawaited(_drain(conversationId));
    return message;
  }

  /// Queues [images] (picked together) for [conversationId] like [enqueueFile] and shows every pending bubble at once. Each photo is first copied into the app's own folder (so it survives the app being killed and is sent when the network is back); when any copy fails nothing is queued and the Err says so. The caption [body] goes with the first photo only; only the first answers [replyTo]. Photos picked together become albums of at most 10 sharing one group id (a lone leftover photo stays a plain photo). When given, [onAllSent] runs once after the last of these photos was stored (not after a refusal, not after an app restart).
  Future<Result<void>> enqueuePhotos(
    String conversationId,
    List<PickedImage> images, {
    String body = '',
    Message? replyTo,
    void Function()? onAllSent,
  }) async {
    if (images.isEmpty) return const Ok(null);
    final me = _me;
    final files = ref.read(deviceFilesProvider);
    final items = <_QueuedSend>[];
    final created = DateTime.now();
    String? writing; // a copy that may be left half written
    try {
      for (var start = 0; start < images.length; start += 10) {
        final end = start + 10 < images.length ? start + 10 : images.length;
        final group = end - start > 1 ? randomMessageId() : null;
        for (var i = start; i < end; i++) {
          final image = images[i];
          final id = randomMessageId();
          final name = 'photo.${image.extension}';
          final path = await files.pathFor(id, name);
          writing = path;
          // shortcut: sync write on the UI isolate, a photo is at most a few MB; upgrade to async if a slow phone shows jank.
          File(path).writeAsBytesSync(image.bytes, flush: true);
          writing = null;
          final caption = i == 0 ? body : '';
          final reply = i == 0 ? replyTo : null;
          items.add(
            _QueuedSend(
              message: Message(
                id: id,
                conversationId: conversationId,
                senderId: me ?? '',
                body: caption.trim(),
                createdAt: created.add(Duration(microseconds: i)),
                sending: true,
                replyTo: reply?.id,
                localImage: image.bytes,
                attachmentPreview: image.preview,
                photoGroup: group,
              ),
              body: caption,
              replyTo: reply,
              onSent: i == images.length - 1 ? onAllSent : null,
              photo: QueuedPhoto(
                file: PickedFile(
                  id: id,
                  path: path,
                  name: name,
                  mime: image.contentType,
                  size: image.bytes.length,
                ),
                preview: image.preview,
                group: group,
              ),
            ),
          );
        }
      }
    } catch (_) {
      if (writing != null) _deleteKept(writing);
      for (final i in items) {
        _deleteKept(i.photo!.file.path);
      }
      return Err(
        NetworkFailure.localized((s) => s.failMessageSave, retryable: true),
      );
    }
    if (!ref.mounted || _me != me) {
      // somebody else signed in while the photos were copied
      for (final i in items) {
        _deleteKept(i.photo!.file.path);
      }
      return const Err(DeniedFailure());
    }
    _queues.putIfAbsent(conversationId, () => []).addAll(items);
    _publish(conversationId);
    // The caption is a text he sent: kept like one, the box only emptied when it is what stands there.
    if (body.trim().isNotEmpty) {
      final drafts = ref.read(draftsProvider.notifier);
      final first = items.first;
      drafts.sending(
        conversationId,
        first.message.id,
        body,
        keepText: drafts.draftFor(conversationId).text != body,
      );
      first.fromBox = true;
      first.boxWritten = drafts.written(conversationId);
    }
    _persist();
    ref.read(replyingToProvider.notifier).clear();
    final drafts = ref.read(draftsProvider.notifier);
    drafts.setReply(conversationId, null);
    unawaited(_drain(conversationId));
    return const Ok(null);
  }

  /// A chat video is being shrunk or waits for it.
  bool get hasVideoToShrink =>
      _queues.values.any((q) => q.any((i) => i.video != null));

  /// Cancels a video still waiting to be shrunk or being shrunk (nothing is
  /// sent, its files go). A video already uploading cannot be cancelled.
  /// Returns whether it was cancelled.
  bool cancelVideo(String conversationId, String id) {
    final items = _queues[conversationId];
    if (items == null) return false;
    final at = items.indexWhere((i) => i.message.id == id && i.video != null);
    if (at < 0) return false;
    if (identical(_next(items), items[at]) &&
        (_runs[conversationId]?.draining ?? false)) {
      unawaited(ref.read(deviceVideosProvider).cancelCompression());
    }
    final item = items.removeAt(at);
    _forgetVideo(item);
    _publish(conversationId);
    _persist();
    return true;
  }

  // Also removes a queued photo's kept file.
  void _forgetVideo(_QueuedSend item) {
    ref.read(videoProgressProvider.notifier).clear(item.message.id);
    final video = item.video;
    if (video != null) {
      if (_hasLineStore) {
        _spentVideos.add(video);
      } else {
        unawaited(ref.read(deviceVideosProvider).discard(video));
      }
    }
    final photo = item.photo;
    if (photo != null) _spent.add(photo.file.path);
  }

  bool get _hasLineStore {
    try {
      ref.read(sendQueueStoreProvider);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Saves everything still queued so the app being killed loses nothing.
  void _persist() => storeWrite(_persistNow());

  /// [item] left the queue for good (sent or refused): the draft stops holding its text.
  void _leftBox(_QueuedSend item) {
    if (!item.fromBox) return;
    item.fromBox = false;
    item.boxWritten = null;
    ref
        .read(draftsProvider.notifier)
        .landed(item.message.conversationId, item.message.id);
  }

  /// Like [_persist] but completes when the queue is saved (a locked text needs its queue row to exist before its ciphertext is stored on it).
  Future<void> _persistNow() {
    final me = _me;
    if (me == null) return Future.value();
    final pending = _waiting;
    if (pending != null) return pending;
    final generation = _generation;
    final loaded = _loaded.future;
    final next = _saves.then((_) async {
      await loaded;
      // A change from here on needs its own write, also when this one is skipped.
      _waiting = null;
      if (!ref.mounted || generation != _generation || _me != me) return;
      // While writes fail, only the retry timer and a new message try one.
      final ids = {
        for (final q in _queues.values)
          for (final i in q) i.message.id,
      };
      if ((_saveRetry?.isActive ?? false) && _tried.containsAll(ids)) {
        throw const StoreWriteException();
      }
      _tried = ids;
      try {
        final fresh = [
          for (final i in _queues.values.expand((q) => q))
            if (i.fromBox) i,
        ];
        // The draft holds the text on disk first, so the row removes it in one transaction.
        for (final i in fresh) {
          await i.boxWritten;
        }
        if (!ref.mounted || generation != _generation || _me != me) return;
        final spent = [..._spent];
        final spentVideos = [..._spentVideos];
        final records = [
          for (final i in [..._queues.values.expand((i) => i), ..._held])
            QueuedRecord(
              id: i.message.id,
              conversationId: i.message.conversationId,
              createdAt: i.message.createdAt,
              body: i.body,
              replyTo: i.message.replyTo,
              file: i.file,
              video: i.video,
              location: i.location,
              stickerId: i.stickerId,
              albumId: i.albumId,
              albumName: i.albumId == null ? null : i.message.body,
              photo: i.photo,
              fileKey: i.fileKey,
              fromBox: i.fromBox,
            ),
        ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        await ref.read(sendQueueStoreProvider).save(me, records);
        _saveFailures = 0;
        _saveRetry?.cancel();
        _saveRetry = null;
        _stuckTimer?.cancel();
        _stuckTimer = null;
        _stuck = false;
        for (final path in spent) {
          _deleteKept(path);
          _spent.remove(path);
        }
        for (final video in spentVideos) {
          unawaited(ref.read(deviceVideosProvider).discard(video));
          _spentVideos.remove(video);
        }
        for (final i in fresh) {
          if (!ref.mounted || generation != _generation) return;
          i.fromBox = false;
          i.boxWritten = null;
          ref
              .read(draftsProvider.notifier)
              .landed(i.message.conversationId, i.message.id);
        }
      } catch (e) {
        // A phone that cannot save must not stop him from sending.
        _stuckTimer ??= Timer(_blindAfter, () => _unstick(generation));
        _retrySave(generation);
        throw e is StoreWriteException ? e : StoreWriteException(e);
      }
    });
    _saves = next.catchError((Object _) {});
    _waiting = next;
    return next;
  }

  /// Saves have failed for long: what waits is sent from memory now.
  void _unstick(int generation) {
    if (!ref.mounted || generation != _generation) return;
    _stuck = true;
    if (_paused) return;
    for (final run in _runs.values) {
      run.endPause();
    }
    for (final id in _queues.keys.toList()) {
      unawaited(_drain(id));
    }
  }

  /// A failed save is tried again by itself: after 1, 2, 4 ... then every 60 s.
  void _retrySave(int generation) {
    if (!ref.mounted || generation != _generation) return;
    if (_saveRetry?.isActive ?? false) return;
    final gap = Duration(seconds: min(1 << min(_saveFailures, 6), 60));
    _saveFailures++;
    _saveRetry = Timer(gap, () {
      if (ref.mounted && generation == _generation) _persist();
    });
  }

  /// Brings back the sends saved before the app was killed, ahead of anything
  /// queued since (but behind a send already in flight).
  Future<void> _restore(String userId, [int attempt = 0]) async {
    final generation = _generation;
    final List<QueuedRecord> records;
    try {
      records = await ref.read(sendQueueStoreProvider).load(userId);
    } catch (_) {
      // Not "nothing saved": tried again, and nothing is written meanwhile.
      if (!ref.mounted || generation != _generation) return;
      // A line that stays unreadable must not stop him from sending.
      _blindTimer ??= Timer(_blindAfter, () {
        if (ref.mounted && generation == _generation && !_open.isCompleted) {
          _open.complete();
        }
      });
      final gap = Duration(seconds: min(1 << min(attempt, 6), 60));
      _loadRetry = Timer(gap, () {
        if (ref.mounted && generation == _generation) {
          unawaited(_restore(userId, attempt + 1));
        }
      });
      return;
    }
    if (!ref.mounted || generation != _generation) return;
    final loaded = _loaded;
    final open = _open;
    _blindTimer?.cancel();
    // Before any save: a save would drop these rows without a word.
    await _sayLost(userId);
    if (!ref.mounted || generation != _generation) return;
    if (_me == userId) _sweep(records);
    if (_me != userId || records.isEmpty) {
      if (!loaded.isCompleted) loaded.complete();
      if (!open.isCompleted) open.complete();
      return;
    }
    final known = {
      for (final items in _queues.values)
        for (final i in items) i.message.id,
    };
    final restored = <String, List<_QueuedSend>>{};
    for (final r in records) {
      if (known.contains(r.id) || _gone.contains(r.conversationId)) continue;
      restored
          .putIfAbsent(r.conversationId, () => [])
          .add(
            _QueuedSend(
              message: Message(
                id: r.id,
                conversationId: r.conversationId,
                senderId: userId,
                body: r.location?.body ?? r.albumName ?? r.body.trim(),
                createdAt: r.createdAt,
                sending: true,
                replyTo: r.replyTo,
                location: r.location,
                stickerId: r.stickerId,
                albumCard: r.albumId != null,
                albumId: r.albumId,
                file: r.file?.attached ?? r.video?.attached,
                localImage: r.photo == null
                    ? null
                    : _readKept(r.photo!.file.path),
                attachmentPreview: r.photo?.preview,
                photoGroup: r.photo?.group,
              ),
              body: r.body,
              replyTo: null,
              file: r.file,
              video: r.video,
              photo: r.photo,
              location: r.location,
              stickerId: r.stickerId,
              albumId: r.albumId,
            )..fileKey = r.fileKey,
          );
    }
    for (final e in restored.entries) {
      final items = _queues.putIfAbsent(e.key, () => []);
      final at = (_runs[e.key]?.draining ?? false) && items.isNotEmpty ? 1 : 0;
      items.insertAll(at, e.value);
      _publish(e.key);
    }
    if (!loaded.isCompleted) loaded.complete();
    if (!open.isCompleted) open.complete();
    // Rows of a chat that is gone leave the disk too.
    if (records.any((r) => _gone.contains(r.conversationId))) _persist();
    for (final id in restored.keys) {
      unawaited(_drain(id));
    }
  }

  /// Says once, in its chat, that a waiting send is gone with its file.
  Future<void> _sayLost(String userId) async {
    final store = ref.read(sendQueueStoreProvider);
    if (store is! QueuedLosses) return;
    final Set<String> chats;
    try {
      chats = await (store as QueuedLosses).takeLost(userId);
    } catch (_) {
      return; // The rows stay; said at the next start.
    }
    if (!ref.mounted || _me != userId) return;
    final drafts = ref.read(draftsProvider.notifier);
    for (final chat in chats) {
      drafts.restoreFailure(
        chat,
        const [],
        null,
        NetworkFailure.localized((s) => s.failMessageSave),
      );
    }
  }

  /// A kill between the save of a shrunk video's row and the delete leaves its source: removed at start.
  static void _sweep(List<QueuedRecord> records) {
    for (final r in records) {
      final file = r.file;
      if (file == null || !file.attached.isVideo) continue;
      try {
        for (final f in File(file.path).parent.listSync(followLinks: false)) {
          if (f is! File || f.path == file.path) continue;
          if (f.uri.pathSegments.last.startsWith('source.')) f.deleteSync();
        }
      } catch (_) {}
    }
  }

  /// Cancels every scheduled retry without touching what is queued -- a
  /// chat waiting out a network failure just waits silently until
  /// [resumeForeground], instead of burning through backoff attempts (or
  /// waking the OS) while nobody can see the result. Wired from
  /// `AppLifecycleListener.onHide` in app/sis_app.dart's `SessionGate`.
  void pauseForBackground() {
    _paused = true;
    for (final run in _runs.values) {
      run.endPause();
    }
  }

  /// Retries every conversation with something still queued at once, from a
  /// fresh backoff ladder -- returning to the app should feel like normal
  /// sending, not like waiting out whatever was left of the previous delay.
  /// Wired from `AppLifecycleListener.onResume` in app/sis_app.dart's
  /// `SessionGate`, the same hook that already rechecks for an update.
  void resumeForeground() {
    _paused = false;
    for (final run in _runs.values) {
      run
        ..retries = 0
        ..endPause();
    }
    // One more try for each send that stepped aside.
    for (final item in _queues.values.expand((items) => items)) {
      item.faults = min(item.faults, SendLimits.triesBeforeAside - 1);
    }
    for (final conversationId in _queues.keys.toList()) {
      unawaited(_drain(conversationId));
    }
  }

  /// Sends [conversationId]'s queued items to the server, one at a time, in
  /// order. A send leaves the queue only when it is stored or refused for good
  /// (see [_refuse]); no connection, a busy server or an expired sign-in keeps
  /// everything as it was, without a notice, and tries again after a pause
  /// (see [SendLimits]). A message the server fails again and again lets the
  /// ones behind it go first and stays waiting (see [_next]).
  Future<void> _drain(String conversationId) async {
    final run = _runs.putIfAbsent(
      conversationId,
      () => _ChatRun(conversationId, _me),
    );
    if (run.draining || run.held) return;
    run.draining = true;
    final refused = <_QueuedSend>[]; // of this run: order and one notice
    while (true) {
      final items = _queues[conversationId];
      if (items == null) break;
      final item = _next(items);
      if (item == null) break;
      final progress = ref.read(videoProgressProvider.notifier);
      if (item.video != null) {
        final failure = await _shrink(run, item);
        if (_over(run)) return;
        if (failure != null) {
          _refuse(run, items, item, failure, refused);
        }
        if (item.video != null) continue; // refused, or cancelled meanwhile
      }
      final file = item.file;
      final isVideo = file?.attached.isVideo ?? false;
      if (isVideo) {
        progress.set(item.message.id, const VideoProgress(VideoStage.sending));
      }
      final result = await _send(run, item);
      if (_over(run)) return;
      switch (result) {
        case Ok(:final value):
          run.retries = 0;
          _renewedAt = null;
          items.remove(item);
          _leftBox(item);
          final kept = item.photo;
          if (kept != null) _spent.add(kept.file.path);
          item.onSent?.call();
          progress.clear(item.message.id);
          // Published once with the stored row in place of the pending
          // bubble, so a listening MessagesController can upsert it by id
          // before the very next publish drops it from here for good.
          final resolved = {...state};
          resolved[conversationId] = [value, for (final i in items) i.message];
          state = resolved;
          _publish(conversationId);
          _persist();
        case Err(:final failure):
          if (failure is! NetworkFailure || !failure.retryable) {
            _refuse(run, items, item, failure, refused);
            continue;
          }
          return _retryLater(run, item, failure);
      }
    }
    run.draining = false;
  }

  /// Shrinks the video of [item] before its first try; the failure when that is refused. A video that is gone meanwhile (cancelled, or the run is over) keeps [item.video] and its files are deleted.
  Future<Failure?> _shrink(_ChatRun run, _QueuedSend item) async {
    final video = item.video;
    if (video == null) return null;
    final progress = ref.read(videoProgressProvider.notifier);
    final id = item.message.id;
    progress.set(id, const VideoProgress(VideoStage.compressing));
    final shrunk = await ref
        .read(deviceVideosProvider)
        .compress(
          // The source is kept here and deleted below, after the row is saved.
          VideoSource(
            id: video.id,
            path: video.path,
            name: video.name,
            size: video.size,
            durationMs: video.durationMs,
            width: video.width,
            height: video.height,
            thumbPath: video.thumbPath,
            keepSource: () => true,
          ),
          onProgress: (f) {
            if (!_over(run)) {
              progress.set(id, VideoProgress(VideoStage.compressing, f));
            }
          },
        );
    if (!ref.mounted) return null;
    if (_over(run) || !(_queues[run.conversationId]?.contains(item) ?? false)) {
      unawaited(ref.read(deviceVideosProvider).discard(video));
      return null;
    }
    switch (shrunk) {
      case Ok(:final value):
        item.file = value;
        item.video = null;
        // Deleted only once the saved row names the new file: a kill in between loses nothing.
        final keep = video.keepSource?.call() ?? false;
        if (!keep && video.path != value.path) _spent.add(video.path);
        _persist();
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Keeps [item] waiting after a failure that is no refusal, and plans the next try.
  Future<void> _retryLater(
    _ChatRun run,
    _QueuedSend item,
    NetworkFailure failure,
  ) async {
    if (failure.busy == ServerBusy.fault) item.faults++;
    if (failure.busy == ServerBusy.signInExpired) {
      await _renewSignIn();
      if (_over(run)) return;
    }
    final attempt = ++run.retries;
    run.draining = false;
    final isVideo = item.file?.attached.isVideo ?? false;
    if (isVideo) {
      ref
          .read(videoProgressProvider.notifier)
          .set(item.message.id, const VideoProgress(VideoStage.waiting));
    }
    if (_paused) return;
    run.endPause();
    // Typing on must not spend the tries of a message the server cannot take yet.
    run.held =
        failure.retryAfter != null ||
        (failure.busy != null && item.faults < SendLimits.triesBeforeAside);
    run.pause = Timer(SendLimits.pauseBefore(attempt, failure, _random), () {
      run.endPause();
      if (!_over(run)) unawaited(_drain(run.conversationId));
    });
  }

  /// One try of [item]. A group that was locked while the phone still thought it was not takes it on the second go.
  Future<Result<Message>> _send(_ChatRun run, _QueuedSend item) async {
    final sent = await _sendOnce(run, item);
    if (sent is! Err<Message> ||
        sent.failure is! GroupKeysStaleFailure ||
        _over(run)) {
      return sent;
    }
    ref.read(groupLockerProvider).stale(run.conversationId);
    return _sendOnce(run, item);
  }

  /// The request of one try of [item], by its kind.
  Future<Result<Message>> _sendOnce(_ChatRun run, _QueuedSend item) async {
    final conversationId = run.conversationId;
    final file = item.file;
    final isVideo = file?.attached.isVideo ?? false;
    final location = item.location;
    final progress = ref.read(videoProgressProvider.notifier);
    void onProgress(double f) {
      if (isVideo && !_over(run)) {
        progress.set(item.message.id, VideoProgress(VideoStage.sending, f));
      }
    }

    if (item.stickerId != null ||
        item.albumId != null ||
        location != null ||
        item.photo != null ||
        file != null) {
      final locked = await _sendLocked(run, item, onProgress);
      if (_over(run)) return const Err(DeniedFailure());
      if (locked != null) return locked;
    }
    return item.stickerId != null
        ? await _sendSticker(conversationId, item)
        : item.albumId != null
        ? await _sendStickerAlbum(conversationId, item)
        : location != null
        ? await _sendLocation(conversationId, item.message, location)
        : item.photo != null
        ? await _sendPhoto(conversationId, item)
        : file != null
        ? await ref
              .read(chatFileRepositoryProvider)
              .send(
                conversationId,
                file,
                replyTo: item.message.replyTo,
                onProgress: isVideo ? onProgress : null,
              )
        : await _sendText(run, item);
  }

  /// The send to try now: the oldest that has not stepped aside; null when all have (they wait for [resumeForeground]).
  _QueuedSend? _next(List<_QueuedSend> items) => items
      .where((item) => item.faults < SendLimits.triesBeforeAside)
      .firstOrNull;

  /// Takes only [item] out of this conversation's queue and hands its typed
  /// text back to the draft at once, behind the texts [refused] earlier in
  /// this run and with one notice for all of them; its photo or video file
  /// that never got sent is deleted.
  void _refuse(
    _ChatRun run,
    List<_QueuedSend> items,
    _QueuedSend item,
    Failure failure,
    List<_QueuedSend> refused,
  ) {
    items.remove(item);
    _leftBox(item);
    run.retries = 0;
    _forgetVideo(item);
    _publish(run.conversationId);
    final drafts = ref.read(draftsProvider.notifier);
    drafts.restoreFailure(
      run.conversationId,
      [if (item.body.isNotEmpty) item.body],
      item.replyTo,
      refused.isEmpty ? failure : null,
      after: [
        for (final r in refused)
          if (r.body.isNotEmpty) r.body,
      ].join('\n'),
    );
    // The saved queue forgets a refused text only once the draft write has
    // succeeded; until then every save of the queue still holds it.
    final saved = drafts.written(run.conversationId);
    if (saved == null) {
      _persist();
    } else {
      if (item.file == null &&
          item.video == null &&
          item.photo == null &&
          item.location == null &&
          item.stickerId == null &&
          item.albumId == null &&
          item.body.isNotEmpty) {
        _held.add(item);
      }
      unawaited(
        saved.then((ok) {
          if (!ref.mounted || _me != run.owner) return;
          if (ok) _held.remove(item);
          _persist();
        }),
      );
    }
    refused.add(item);
  }

  /// Stores the place through the location repository; on success the stored
  /// copy of the pending bubble stands in for the server row (the live feed
  /// replaces it by id).
  Future<Result<Message>> _sendLocation(
    String conversationId,
    Message pending,
    SharedLocation location,
  ) async {
    final sent = await ref
        .read(locationShareRepositoryProvider)
        .send(conversationId, pending.id, location);
    return switch (sent) {
      Ok() => Ok(pending.stored()),
      Err(:final failure) => Err(failure),
    };
  }

  /// Stores the sticker through the sticker repository; on success the stored copy of the pending bubble stands in for the server row.
  Future<Result<Message>> _sendSticker(
    String conversationId,
    _QueuedSend item,
  ) async {
    final sent = await ref
        .read(stickerRepositoryProvider)
        .send(
          conversationId,
          item.message.id,
          item.stickerId!,
          replyTo: item.message.replyTo,
        );
    return switch (sent) {
      Ok() => Ok(item.message.stored()),
      Err(:final failure) => Err(failure),
    };
  }

  /// Stores the album card through the sticker repository, like [_sendSticker].
  Future<Result<Message>> _sendStickerAlbum(
    String conversationId,
    _QueuedSend item,
  ) async {
    final sent = await ref
        .read(stickerRepositoryProvider)
        .sendAlbum(conversationId, item.message.id, item.albumId!);
    return switch (sent) {
      Ok() => Ok(item.message.stored()),
      Err(:final failure) => Err(failure),
    };
  }

  /// Sends a queued photo through the chat repository under its own message id (a retried send stores one message, never two). The stored copy keeps the phone's own bytes so the bubble does not flicker. A kept file that is gone cannot be sent: refused.
  Future<Result<Message>> _sendPhoto(
    String conversationId,
    _QueuedSend item,
  ) async {
    final photo = item.photo!;
    final bytes = item.message.localImage ?? _readKept(photo.file.path);
    if (bytes == null) return const Err(DeniedFailure());
    final sent = await ref
        .read(chatRepositoryProvider)
        .sendImage(
          conversationId: conversationId,
          image: PickedImage(
            bytes: bytes,
            contentType: photo.file.mime,
            extension: photo.file.name.split('.').last,
            preview: photo.preview,
            photoGroup: photo.group,
            id: item.message.id,
          ),
          body: item.body,
          replyTo: item.message.replyTo,
        );
    return switch (sent) {
      Ok(:final value) => Ok(value.withLocalImage(bytes)),
      Err(:final failure) => Err(failure),
    };
  }

  /// Whether the queue's rows are on disk, as a ciphertext needs before it is stored on one. Ok(false): the line is unreadable, or unwritable for long, and the send goes from memory (a text stays in the unsent text until the server has it). Err, retryable: not sent now, the queue keeps it.
  Future<Result<bool>> _rowSaved(_ChatRun run) async {
    await _open.future;
    if (_over(run)) return const Err(DeniedFailure());
    if (!_loaded.isCompleted) return const Ok(false);
    var saved = true;
    try {
      await _persistNow();
    } on StoreWriteException {
      if (!_stuck) {
        return Err(
          NetworkFailure.localized((s) => s.failMessageSave, retryable: true),
        );
      }
      saved = false;
    }
    return _over(run) ? const Err(DeniedFailure()) : Ok(saved);
  }

  /// Sends a queued photo, file, video, voice note, place, sticker or album card locked; null when this chat is not a private one. An Err is handled like any send failure: nothing is sent another way.
  Future<Result<Message>?> _sendLocked(
    _ChatRun run,
    _QueuedSend item,
    void Function(double) onProgress,
  ) async {
    final sender = ref.read(lockedSenderProvider);
    switch (await sender.mayLock(run.conversationId)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: false):
        return null;
      case Ok():
    }
    if (_over(run)) return const Err(DeniedFailure());
    final photo = item.photo;
    final file = item.file;
    final LockedFile? locked;
    if (photo != null) {
      final bytes = item.message.localImage ?? _readKept(photo.file.path);
      if (bytes == null) return const Err(DeniedFailure());
      locked = LockedPhoto(bytes);
    } else if (file != null) {
      locked = LockedDocument(file.path, coverPath: file.thumbPath);
    } else if (item.stickerId case final sticker?) {
      locked = LockedSender.stickerFile(sticker);
    } else {
      locked = null;
    }
    if (locked != null) item.fileKey ??= newFileKey();
    final bool saved;
    switch (await _rowSaved(run)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        saved = value;
    }
    final result = await sender.send(
      photo != null && item.message.localImage == null
          ? item.message.withLocalImage((locked! as LockedPhoto).bytes)
          : file != null
          ? item.message.withFile(file.attached)
          : item.message,
      file: locked,
      fileKey: item.fileKey,
      queued: saved,
      kept: item.locked,
      onLocked: saved ? null : (value) => item.locked = value,
      onProgress: onProgress,
    );
    if (_over(run)) return const Err(DeniedFailure());
    return switch (result) {
      Ok(:final value) => _shownSent(value),
      _ => result,
    };
  }

  /// Sends a text. A direct human chat whose partner has verified keys, and a locked group, get the text locked on this phone (ciphertext only goes to the server); any other chat gets it plain. When locking fails the text is NOT sent at all (never plain): the Err is handled like any send failure.
  Future<Result<Message>> _sendText(_ChatRun run, _QueuedSend item) async {
    final conversationId = run.conversationId;
    final text = item.body.trim();
    if (!isSendableBody(text)) return const Err(DeniedFailure());
    final bool blind;
    switch (await _rowSaved(run)) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        blind = !value;
    }
    final kept = item.locked;
    Future<Result<QueuedCiphertext?>> seal([GroupKeysStaleFailure? after]) =>
        ref
            .read(textLockerProvider)
            .lock(
              conversationId: conversationId,
              messageId: item.message.id,
              text: text,
              card: item.preview?.preview,
              queued: _loaded.isCompleted,
              after: after,
            );
    final lock = kept != null ? Ok<QueuedCiphertext?>(kept) : await seal();
    if (_over(run)) return const Err(DeniedFailure());
    switch (lock) {
      case Err(:final failure):
        // Sent from memory but the key state cannot be saved: nothing goes, the text waits.
        if (!blind ||
            (failure is! SessionStoreFailure &&
                failure is! SearchLimitFailure)) {
          return Err(failure);
        }
        // The server's limit on key claims: it waits, never refused, and is asked once a minute (busy makes the pause honour retryAfter).
        final limited = failure is SearchLimitFailure;
        return Err(
          NetworkFailure(
            failureStrings.failMessageSave,
            retryable: true,
            busy: limited ? ServerBusy.later : null,
            retryAfter: limited ? SendLimits.longestPause : null,
          ),
        );
      case Ok(value: null):
        return ref
            .read(chatRepositoryProvider)
            .send(
              id: item.message.id,
              conversationId: conversationId,
              body: item.body,
              replyTo: item.message.replyTo,
              preview: item.preview,
            );
      case Ok(:final value?):
        final repository = ref.read(encryptedMessageRepositoryProvider);
        if (repository == null) return const Err(DeniedFailure());
        final sent = await sendWithFreshKeys(
          value,
          send: (locked) {
            if (blind) item.locked = locked;
            return repository.send(
              id: item.message.id,
              conversationId: conversationId,
              ciphertext: locked.ciphertext,
              olmType: locked.olmType,
              replyTo: item.message.replyTo,
            );
          },
          again: seal,
        );
        if (_over(run)) return const Err(DeniedFailure());
        // The stored row only holds the placeholder: this phone keeps the text, and the card without its picture (a locked chat never uploads it).
        return switch (sent) {
          Ok(:final value) => _shownSent(
            value.withPlain(text, item.preview?.preview.withImagePath(null)),
          ),
          Err(:final failure) => Err(failure),
        };
    }
  }

  /// The readable copy of a just-sent locked text becomes the list preview (the server row only holds the placeholder).
  Result<Message> _shownSent(Message readable) {
    ref.read(conversationListProvider.notifier).showSent(readable);
    return Ok(readable);
  }

  static final _random = Random();

  /// When the last sign-in renewal ended; null again once a message was sent,
  /// which proves the sign-in works.
  DateTime? _renewedAt;
  Future<void>? _renewing;

  /// Renews the expired sign-in, once for all chats. A failed renewal changes
  /// nothing here: the message waits and is tried again. After a renewal, no
  /// other one runs for SendLimits.longestPause, unless a message was sent since.
  Future<void> _renewSignIn() async {
    final renew = ref.read(renewSignInProvider);
    final last = _renewedAt;
    if (renew == null) return;
    if (last != null &&
        DateTime.now().difference(last).abs() < SendLimits.longestPause) {
      return;
    }
    await (_renewing ??= renew()
        .timeout(SendLimits.longestPause)
        .then<void>((_) {}, onError: (_) {})
        .whenComplete(() {
          _renewing = null;
          _renewedAt = DateTime.now();
        }));
  }

  // shortcut: sync file IO on the UI isolate, a photo is at most a few MB; upgrade to async if a slow phone shows jank.
  static Uint8List? _readKept(String path) {
    try {
      return File(path).readAsBytesSync();
    } catch (_) {
      return null;
    }
  }

  static void _deleteKept(String path) {
    try {
      File(path).deleteSync();
    } catch (_) {}
  }
}

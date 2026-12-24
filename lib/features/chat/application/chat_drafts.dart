import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../../core/send_moved.dart';
import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import '../domain/attachment.dart';
import '../domain/file_attachment.dart';
import '../domain/link_preview.dart';
import '../domain/message.dart';
import '../domain/message_store.dart' show StoreWriteException;
import '../domain/send_queue_store.dart';
import '../domain/shared_location.dart';
import '../domain/video.dart';
import 'chat_controllers.dart';
import 'send_limits.dart';
import 'store_write.dart';
import 'text_locker.dart';

/// One conversation's composer state kept while it is off screen: the typed
/// text and who it replies to, if anyone. Never written to disk -- see
/// [DraftsController]. Edit mode is never a draft (see message_screen.dart's
/// `_ComposerState`): its text lives only in the text field while editing,
/// never here.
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

/// Every conversation's draft, keyed by id. Kept only while the app runs
/// (never written to disk, per "Unsent text stays in each chat", 2026-09-28)
/// and cleared for a new account, like every other per-account state here.
final draftsProvider = NotifierProvider<DraftsController, Map<String, Draft>>(
  DraftsController.new,
);

class DraftsController extends Notifier<Map<String, Draft>> {
  /// The refused texts already put in front of each draft: the next one goes
  /// behind them, so they keep their typed order.
  final _restored = <String, String>{};

  @override
  Map<String, Draft> build() {
    ref.watch(currentUserIdProvider);
    _restored.clear();
    return const {};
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
    final current = draftFor(conversationId);
    _apply(
      conversationId,
      Draft(text: current.text, replyTo: replyTo, failure: current.failure),
    );
  }

  /// Ends the draft outright: sending, or the box emptied with nothing left
  /// to reply to.
  void clear(String conversationId) {
    if (!state.containsKey(conversationId)) return;
    state = {...state}..remove(conversationId);
  }

  /// A failed send's unsent [bodies] (typed order) go back in front of
  /// whatever is already drafted, joined with a newline; the reply target is
  /// restored only when the draft has none of its own; [failure] is stashed
  /// to show once -- at once if this conversation's composer is already
  /// open, or the next time it opens. With [inOrder] they go behind the texts
  /// an earlier call put there, so sends refused one after the other keep
  /// their typed order.
  void restoreFailure(
    String conversationId,
    List<String> bodies,
    Message? replyTo,
    Failure failure, {
    bool inOrder = false,
  }) {
    final current = draftFor(conversationId);
    final block = bodies.join('\n');
    final before = _restored[conversationId];
    var own = current.text;
    var refused = block;
    if (inOrder &&
        before != null &&
        block.isNotEmpty &&
        (own == before || own.startsWith('$before\n'))) {
      refused = '$before\n$block';
      own = own == before ? '' : own.substring(before.length + 1);
    }
    if (block.isNotEmpty) _restored[conversationId] = refused;
    final text = block.isEmpty
        ? current.text
        : own.isEmpty
        ? refused
        : '$refused\n$own';
    _apply(
      conversationId,
      Draft(text: text, replyTo: current.replyTo ?? replyTo, failure: failure),
    );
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

  void _apply(String conversationId, Draft draft) {
    if (draft.isEmpty) {
      clear(conversationId);
    } else {
      state = {...state, conversationId: draft};
    }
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
  final _draining = <String>{};
  final _retries = <String, int>{};
  final _timers = <String, Timer>{};

  /// Chats whose busy server is given its pause: a new message there waits for it too.
  final _held = <String>{};

  /// The running try of each chat, ended when nothing moves (see [_try]).
  final _stalls = <String, Timer>{};

  /// True from [pauseForBackground] to [resumeForeground] -- while paused,
  /// [_drain] leaves a retryable failure queued without scheduling a new
  /// timer, so a send that fails just as the app backgrounds does not wake
  /// it later on its own; [resumeForeground] retries everything at once.
  bool _paused = false;

  @override
  Map<String, List<Message>> build() {
    final userId = ref.watch(currentUserIdProvider);
    // A new owner (or none: Denied, signed out) starts with nothing queued --
    // a revoked member's waiting sends are dropped, never retried.
    for (final t in [..._timers.values, ..._stalls.values]) {
      t.cancel();
    }
    _timers.clear();
    _stalls.clear();
    _held.clear();
    _queues.clear();
    _retries.clear();
    _draining.clear();
    ref.onDispose(() {
      for (final t in [..._timers.values, ..._stalls.values]) {
        t.cancel();
      }
    });
    if (userId != null) unawaited(_restore(userId));
    return const {};
  }

  String? get _me => switch (ref.read(sessionControllerProvider).value) {
    Allowed(:final member) => member.userId,
    _ => null,
  };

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
    _queues
        .putIfAbsent(conversationId, () => [])
        .add(
          _QueuedSend(
            message: message,
            body: body,
            replyTo: replyTo,
            preview: draft,
          ),
        );
    _publish(conversationId);
    _persist();
    if (!keepComposer) {
      ref.read(replyingToProvider.notifier).clear();
      ref.read(draftsProvider.notifier).clear(conversationId);
    }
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

  /// Drops everything queued for [conversationId] outright, and cancels any
  /// retry it was waiting on -- used when the member has left or been
  /// removed from it (see GroupController), never sent into a conversation
  /// they can no longer write to. Unlike a refused send ([_drain]'s own
  /// [Err] path), the bodies are not worth restoring to the draft: the
  /// conversation itself explains why, in its disabled write box. Returns
  /// whether anything was actually dropped, so the caller can decide
  /// whether "unsent messages were not sent" needs saying.
  bool dropForLeft(String conversationId) {
    final items = _queues.remove(conversationId);
    _timers.remove(conversationId)?.cancel();
    _stalls.remove(conversationId)?.cancel();
    _held.remove(conversationId);
    _retries.remove(conversationId);
    _draining.remove(conversationId);
    if (items == null || items.isEmpty) return false;
    for (final i in items) {
      _forgetVideo(i);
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
    ref.read(replyingToProvider.notifier).clear();
    ref.read(draftsProvider.notifier).setReply(conversationId, null);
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
                senderId: _me ?? '',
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
    if (!ref.mounted) return const Err(DeniedFailure());
    _queues.putIfAbsent(conversationId, () => []).addAll(items);
    _publish(conversationId);
    _persist();
    ref.read(replyingToProvider.notifier).clear();
    ref.read(draftsProvider.notifier).setReply(conversationId, null);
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
        _draining.contains(conversationId)) {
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
      unawaited(ref.read(deviceVideosProvider).discard(video));
    }
    final photo = item.photo;
    if (photo != null) _deleteKept(photo.file.path);
  }

  /// Saves everything still queued so the app being killed loses nothing.
  void _persist() => storeWrite(_persistNow());

  /// Like [_persist] but completes when the queue is saved (a locked text needs its queue row to exist before its ciphertext is stored on it).
  Future<void> _persistNow() async {
    final me = _me;
    if (me == null) return;
    final records = [
      for (final items in _queues.values)
        for (final i in items)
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
          ),
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    await ref.read(sendQueueStoreProvider).save(me, records);
  }

  /// Brings back the sends saved before the app was killed, ahead of anything
  /// queued since (but behind a send already in flight).
  Future<void> _restore(String userId) async {
    final records = await ref.read(sendQueueStoreProvider).load(userId);
    if (!ref.mounted || _me != userId || records.isEmpty) return;
    final known = {
      for (final items in _queues.values)
        for (final i in items) i.message.id,
    };
    final restored = <String, List<_QueuedSend>>{};
    for (final r in records) {
      if (known.contains(r.id)) continue;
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
            ),
          );
    }
    for (final e in restored.entries) {
      final items = _queues.putIfAbsent(e.key, () => []);
      final at = _draining.contains(e.key) && items.isNotEmpty ? 1 : 0;
      items.insertAll(at, e.value);
      _publish(e.key);
      unawaited(_drain(e.key));
    }
  }

  /// Cancels every scheduled retry without touching what is queued -- a
  /// chat waiting out a network failure just waits silently until
  /// [resumeForeground], instead of burning through backoff attempts (or
  /// waking the OS) while nobody can see the result. Wired from
  /// `AppLifecycleListener.onHide` in app/sis_app.dart's `SessionGate`.
  void pauseForBackground() {
    _paused = true;
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _held.clear();
  }

  /// Retries every conversation with something still queued at once, from a
  /// fresh backoff ladder -- returning to the app should feel like normal
  /// sending, not like waiting out whatever was left of the previous delay.
  /// Wired from `AppLifecycleListener.onResume` in app/sis_app.dart's
  /// `SessionGate`, the same hook that already rechecks for an update.
  void resumeForeground() {
    _paused = false;
    _retries.clear();
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _held.clear();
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
    if (_draining.contains(conversationId) || _held.contains(conversationId)) {
      return;
    }
    _draining.add(conversationId);
    var told = false; // a refusal of this run already has its notice
    while (true) {
      final items = _queues[conversationId];
      if (items == null || items.isEmpty) break;
      final item = _next(items);
      final progress = ref.read(videoProgressProvider.notifier);
      final video = item.video;
      if (video != null) {
        final id = item.message.id;
        progress.set(id, const VideoProgress(VideoStage.compressing));
        final shrunk = await ref
            .read(deviceVideosProvider)
            .compress(
              video,
              onProgress: (f) {
                if (ref.mounted) {
                  progress.set(id, VideoProgress(VideoStage.compressing, f));
                }
              },
            );
        if (!ref.mounted) return;
        if (!(_queues[conversationId]?.contains(item) ?? false)) {
          // Cancelled while it was being shrunk.
          unawaited(ref.read(deviceVideosProvider).discard(video));
          continue;
        }
        switch (shrunk) {
          case Ok(:final value):
            item.file = value;
            item.video = null;
            _persist();
          case Err(:final failure):
            _refuse(conversationId, items, item, failure, told: told);
            told = true;
            continue;
        }
      }
      final file = item.file;
      final isVideo = file?.attached.isVideo ?? false;
      if (isVideo) {
        progress.set(item.message.id, const VideoProgress(VideoStage.sending));
      }
      final renewed = _renewals;
      final result = await _try(conversationId, item);
      if (!ref.mounted) return;
      switch (result) {
        case Ok(:final value):
          _retries.remove(conversationId);
          items.remove(item);
          final kept = item.photo;
          if (kept != null) _deleteKept(kept.file.path);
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
            _refuse(conversationId, items, item, failure, told: told);
            told = true;
            continue;
          }
          if (failure.busy == ServerBusy.fault) item.faults++;
          if (failure.busy == ServerBusy.signInExpired) {
            await _renewSignIn(renewed);
            if (!ref.mounted) return;
          }
          final attempt = (_retries[conversationId] ?? 0) + 1;
          _retries[conversationId] = attempt;
          _draining.remove(conversationId);
          if (isVideo) {
            progress.set(
              item.message.id,
              const VideoProgress(VideoStage.waiting),
            );
          }
          if (_paused) return;
          // Typing on must not spend the tries of a message the server cannot take yet.
          if (failure.retryAfter != null ||
              (failure.busy != null &&
                  item.faults < SendLimits.triesBeforeAside)) {
            _held.add(conversationId);
          }
          _timers[conversationId]?.cancel();
          _timers[conversationId] = Timer(
            SendLimits.pauseBefore(attempt, failure, _random),
            () {
              _timers.remove(conversationId);
              _held.remove(conversationId);
              if (ref.mounted) unawaited(_drain(conversationId));
            },
          );
          return;
      }
    }
    _draining.remove(conversationId);
  }

  /// The request of one try of [item], by its kind.
  Future<Result<Message>> _send(String conversationId, _QueuedSend item) async {
    final file = item.file;
    final isVideo = file?.attached.isVideo ?? false;
    final location = item.location;
    final progress = ref.read(videoProgressProvider.notifier);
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
                onProgress: isVideo
                    ? (f) {
                        if (ref.mounted) {
                          progress.set(
                            file.id,
                            VideoProgress(VideoStage.sending, f),
                          );
                        }
                      }
                    : null,
              )
        : await _sendText(conversationId, item);
  }

  /// The send to try now: the oldest that has not stepped aside; when all have, the one the server failed least often.
  _QueuedSend _next(List<_QueuedSend> items) {
    var next = items.first;
    for (final item in items) {
      if (item.faults < SendLimits.triesBeforeAside) return item;
      if (item.faults < next.faults) next = item;
    }
    return next;
  }

  /// A refusal: takes only [item] out of this conversation's queue and hands its typed text back to the draft with one notice; its photo or video file that never got sent is deleted.
  void _refuse(
    String conversationId,
    List<_QueuedSend> items,
    _QueuedSend item,
    Failure failure, {
    required bool told,
  }) {
    items.remove(item);
    _retries.remove(conversationId);
    _forgetVideo(item);
    _publish(conversationId);
    _persist();
    // The rest of a refused album: no words to give back, one notice is enough.
    if (told && item.body.isEmpty) return;
    ref
        .read(draftsProvider.notifier)
        .restoreFailure(
          conversationId,
          [if (item.body.isNotEmpty) item.body],
          item.replyTo,
          failure,
          inOrder: true,
        );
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

  /// Sends a text. A direct human chat whose partner has verified keys gets the text locked on this phone (ciphertext only goes to the server); any other chat gets it plain. When locking fails the text is NOT sent at all (never plain): the Err is handled like any send failure.
  Future<Result<Message>> _sendText(
    String conversationId,
    _QueuedSend item,
  ) async {
    final text = item.body.trim();
    if (!isSendableBody(text)) return const Err(DeniedFailure());
    // The queue row must exist before the ciphertext is stored on it; when it cannot be saved the text is not sent now (a retryable failure: the queue keeps it and tries again).
    try {
      await _persistNow();
    } on StoreWriteException {
      return Err(
        NetworkFailure.localized((s) => s.failMessageSave, retryable: true),
      );
    }
    if (!ref.mounted) return const Err(DeniedFailure());
    final lock = await ref
        .read(textLockerProvider)
        .lock(
          conversationId: conversationId,
          messageId: item.message.id,
          text: text,
          card: item.preview?.preview,
          queued: true,
        );
    if (!ref.mounted) return const Err(DeniedFailure());
    switch (lock) {
      case Err(:final failure):
        return Err(failure);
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
        final sent = await repository.send(
          id: item.message.id,
          conversationId: conversationId,
          ciphertext: value.ciphertext,
          olmType: value.olmType,
          replyTo: item.message.replyTo,
        );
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

  /// One try of [item]. It ends as "no answer" (tried again later, under the
  /// same message id) when nothing moved for [SendLimits.stall]; every sign of
  /// life the HTTP client reports starts that time anew, so a slow upload is
  /// never cut. The late answer of an ended try is ignored: the next try finds
  /// the stored message.
  Future<Result<Message>> _try(String conversationId, _QueuedSend item) {
    final done = Completer<Result<Message>>();
    Timer? stall;
    void moved() {
      if (done.isCompleted) return;
      stall?.cancel();
      _stalls[conversationId] = stall = Timer(SendLimits.stall, () {
        if (done.isCompleted) return;
        done.complete(
          Err(NetworkFailure.localized((s) => s.failOffline, retryable: true)),
        );
      });
    }

    void end(void Function() complete) {
      stall?.cancel();
      if (!done.isCompleted) complete();
    }

    moved();
    runZoned(
      () => _send(conversationId, item),
      zoneValues: {sendMovedKey: moved},
    ).then(
      (result) => end(() => done.complete(result)),
      onError: (Object e, StackTrace s) => end(() => done.completeError(e, s)),
    );
    return done.future;
  }

  /// Counts the finished sign-in renewals: a try that started before the last
  /// one failed only because it still carried the old sign-in.
  int _renewals = 0;
  Future<void>? _renewing;

  /// Renews the expired sign-in, once for all chats. A failed renewal changes
  /// nothing here: the message waits and is tried again.
  Future<void> _renewSignIn(int seen) async {
    final renew = ref.read(renewSignInProvider);
    if (renew == null || seen != _renewals) return;
    await (_renewing ??= renew()
        .timeout(SendLimits.stall)
        .then<void>((_) => _renewals++, onError: (_) {})
        .whenComplete(() => _renewing = null));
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

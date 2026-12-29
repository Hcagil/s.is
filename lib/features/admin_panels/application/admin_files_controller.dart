import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math' show max, min;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/failure.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/application/chat_drafts.dart';
import '../../chat/domain/attachment.dart';
import '../../chat/domain/file_attachment.dart';
import '../../chat/domain/png_size.dart';
import '../../chat/domain/video.dart';
import '../domain/admin_mock_about.dart';
import '../domain/admin_file.dart';
import '../domain/admin_file_actions.dart';
import '../domain/admin_file_entry.dart';
import '../domain/admin_file_rules.dart';
import '../domain/admin_item.dart';
import '../domain/admin_marks.dart';
import '../domain/admin_mock_approval.dart';
import 'admin_chat_message.dart';
import 'admin_copies.dart';
import 'admin_mock_update.dart';
import 'admin_panels_controller.dart';
import 'admin_panels_state.dart';
import 'admin_picture_size.dart';

/// How long a download waits for the bridge uid of the snapshot before it fails (a retry starts it again when the uid shows up).
const adminFileUidWait = Duration(seconds: 20);

/// How long a replaced (older) mock push is remembered so the next snapshot does not add it again (the pointer itself lives 7 days).
const adminReplacedKeep = Duration(days: 7);

/// A video shrink without any progress for this long is a failed row with retry.
const adminShrinkStall = Duration(seconds: 60);

/// Tells the transfer that a wipe starts, before anything is deleted.
void countAdminWipe(AdminFileTransfer transfer) {
  if (transfer case final AdminWipeAware aware) aware.beginWipe();
}

final adminFileTransferProvider = Provider<AdminFileTransfer>(
  (_) => throw UnimplementedError('override in main'),
);

/// Share, save and read text for a received file (the real one is set in main.dart).
final adminFileActionsProvider = Provider<AdminFileActions>(
  (_) => throw UnimplementedError('override in main'),
);
final adminFileStoreProvider = Provider<AdminFileStore>(
  (_) => MemoryAdminFileStore(),
);
final adminFilesProvider =
    NotifierProvider<AdminFilesController, List<AdminFileEntry>>(
      AdminFilesController.new,
    );

final adminReplacedProvider =
    NotifierProvider<AdminReplaced, List<AdminFileEntry>>(AdminReplaced.new);

/// The replaced (older) mock pushes, so Talk can show them as a quiet card.
class AdminReplaced extends Notifier<List<AdminFileEntry>> {
  @override
  List<AdminFileEntry> build() => const [];
  void set(List<AdminFileEntry> v) => state = v;
}

class AdminFilesController extends Notifier<List<AdminFileEntry>> {
  final Map<String, String> _mime = {};
  // Ids (without the 'u') of own files the computer has named in a message: they arrived.
  final Set<String> _arrived = {};
  final Set<String> _running = {};
  // Downloads that failed only because the bridge uid was not known yet.
  final Set<String> _waitingUid = {};
  // Replaced older mock pushes by item id: never listed, never downloaded again; saved with the entries.
  final Map<String, AdminFileEntry> _replaced = {};
  ProviderSubscription<Object?>? _uidSub;
  ProviderSubscription<AdminConn>? _connSub;
  Timer? _retryTimer;
  int _retryStep = 0;

  /// Seconds between own tries of failed downloads while the direct way is up.
  static const _retryWaits = [30, 60, 120, 300];
  // The uid an ingest brought (the snapshot may not show it yet); wakes a waiting download.
  String? _hintUid;
  Completer<String?>? _uidWaiter;
  Future<String?>? _uidWait;
  final Map<int, Future<void>> _mergeTail = {};
  // wipe() bumps it; async work started before a wipe sees a mismatch and stops.
  int _gen = 0;
  bool _flushingWaiting = false;
  DateTime? _nextTry;
  Duration _retryDelay = const Duration(seconds: 30);
  int get wipes => _gen;
  // Video rows whose source folder is still on the phone.
  final Map<String, VideoSource> _videos = {};

  // Shrinks running now, and picked videos still waiting for their turn.
  int _shrinking = 0;
  int _queued = 0;

  /// The composer says how many picked videos wait for their turn (+n, then -1 each).
  void videosWaiting(int delta) => _queued += delta;

  /// Deletes the copies of picked files that are not sent (locked or wiped
  /// meanwhile).
  Future<void> dropPicked(List<PickedFile> picked) async {
    final transfer = ref.read(adminFileTransferProvider);
    for (final f in picked) {
      await _quiet(() => transfer.deleteFile(f.path), 'delete');
    }
  }

  /// Ends when the last chosen file has sent its message: messages go out in the chosen order.
  Future<void>? _pointerTurn;

  @override
  List<AdminFileEntry> build() {
    ref.onDispose(() {
      _retryTimer?.cancel();
      _uidSub?.close();
      _connSub?.close();
    });
    // Own tries run only with the app in front; coming back tries once at once.
    ref.listen(appVisibleProvider, (_, shown) {
      _retryTimer?.cancel();
      _retryStep = 0;
      if (shown &&
          state.any((e) => e.state == AdminFileState.failed) &&
          ref.read(adminPanelsProvider).conn == AdminConn.direct) {
        unawaited(_retryFailed());
      }
    });
    unawaited(_load());
    return const [];
  }

  final _refused = <String>{};
  final _refusedBack = <(String?, String)>{};

  Future<void> _load() async {
    final gen = _gen;
    final started = ref.read(adminClockProvider)();
    final all = await ref.read(adminFileStoreProvider).load();
    if (!ref.mounted || gen != _gen) return;
    // A video that never finished shrinking cannot be retried after a restart.
    final saved = [
      for (final e in all)
        if (e.state != AdminFileState.replaced &&
            !(e.dir == AdminFileDir.up &&
                e.srcPath == null &&
                e.localPath == null &&
                e.meta?.media == 'video' &&
                e.state != AdminFileState.sent))
          e,
    ];
    // A video that never finished shrinking is dropped: its copy and thumbnail go too.
    for (final e in all) {
      final src = e.shrinkSrc;
      if (src == null || state.any((c) => c.id == e.id)) continue;
      await _quiet(
        () => ref.read(deviceVideosProvider).discard(_sourceOf(e, src)),
        'discard',
      );
    }
    if (!ref.mounted || gen != _gen) return;
    for (final e in all) {
      if (e.state == AdminFileState.replaced) _replaced[e.id] = e;
    }
    _expireTombstones();
    final now = ref.read(adminClockProvider)();
    // Entries added while the store was loading (an early ingest or send) stay.
    final fresh = state.where((c) => !saved.any((s) => s.id == c.id)).toList();
    state = [
      for (final e in saved..sort((a, b) => a.at.compareTo(b.at)))
        if (e.pointer?.base == null)
          (e.pointer != null &&
                  adminFileExpiry(e.pointer!.exp, now) == AdminFileExp.expired)
              ? e.copyWith(state: AdminFileState.expired, clearPointer: true)
              : e,
      ...fresh,
    ];
    _unapprove();
    await _persist();
    if (gen != _gen) return;
    unawaited(_noteSizes());
    unawaited(
      ref.read(mockSweepProvider)({
        for (final e in state)
          if (e.localPath != null) e.localPath!,
      }, started),
    );
    final resume = [
      for (final e in state)
        if (e.dir == AdminFileDir.down &&
            e.pointer != null &&
            (e.state == AdminFileState.receiving ||
                e.state == AdminFileState.failed))
          e.id,
    ];
    if (resume.isEmpty) return;
    // Wait once (at most 20 s) for the bridge uid for the whole resume; a file
    // never waits again after that.
    final uid = _bridgeUidNow() ?? await _awaitBridgeUid();
    for (final id in resume) {
      if (gen != _gen) return;
      if (await _dropIfOlder(id)) continue;
      await _download(id, knownUid: uid, waited: true);
    }
  }

  void _set(String id, AdminFileEntry Function(AdminFileEntry) f) {
    if (!ref.mounted) return;
    state = [for (final e in state) e.id == id ? f(e) : e];
  }

  void _publishReplaced() {
    if (ref.mounted) {
      ref.read(adminReplacedProvider.notifier).set(_replaced.values.toList());
    }
  }

  /// Remembers [e] (an older mock push that was replaced) so ingest skips it.
  void _tombstone(AdminFileEntry e) {
    final now = ref.read(adminClockProvider)().millisecondsSinceEpoch;
    _replaced[e.id] = AdminFileEntry(
      id: e.id,
      dir: e.dir,
      name: e.name,
      size: e.size,
      state: AdminFileState.replaced,
      at: now,
      conv: e.conv,
      preview: e.preview,
      mock: e.mock,
      mockName: e.mockName,
      version: e.version,
      seq: e.seq,
    );
    _publishReplaced();
  }

  void _expireTombstones() {
    final cut =
        ref.read(adminClockProvider)().millisecondsSinceEpoch -
        adminReplacedKeep.inMilliseconds;
    _replaced.removeWhere((_, t) => t.at < cut);
    _publishReplaced();
  }

  Future<void> _persist() async {
    if (!ref.mounted) return;
    _expireTombstones();
    await _quiet(
      () => ref.read(adminFileStoreProvider).save([
        ...state,
        ..._replaced.values,
      ]),
      'save',
    );
  }

  /// Notes the width and height of own photos that have none (chosen through
  /// File, or sent before sizes were kept), so their rows have their full
  /// height at once.
  Future<void> _noteSizes() async {
    final gen = _gen;
    final sizes = <String, ({int w, int h})>{};
    for (final e in [...state]) {
      final path = e.localPath ?? e.srcPath;
      if (path == null ||
          e.dir != AdminFileDir.up ||
          (e.meta?.w != null && e.meta?.h != null) ||
          !adminChatMessage(e).file!.mime.startsWith('image/')) {
        continue;
      }
      final size = await adminPictureSize(path);
      if (size != null) sizes[e.id] = size;
    }
    if (sizes.isEmpty || gen != _gen || !ref.mounted) return;
    state = [
      for (final e in state)
        if (sizes[e.id] case final s?)
          e.copyWith(meta: (e.meta ?? const AdminFileMeta()).withSize(s.w, s.h))
        else
          e,
    ];
    await _persist();
  }

  /// The stage and percentage the chat's video card shows for the row.
  void _video(String id, VideoStage stage, [double f = 0]) {
    if (!ref.mounted) return;
    ref.read(videoProgressProvider.notifier).set(id, VideoProgress(stage, f));
  }

  void _videoDone(String id) {
    if (ref.mounted) ref.read(videoProgressProvider.notifier).clear(id);
  }

  /// Best-effort step: logs the error type only, never the message (it can hold paths).
  Future<void> _quiet(Future<void> Function() f, String what) async {
    try {
      await f();
    } catch (e) {
      dev.log(
        'admin files $what failed: ${e.runtimeType}',
        name: 'sis.adminFiles',
      );
    }
  }

  Future<Failure?> send({
    required String path,
    required String name,
    required String mime,
    required int size,
    String? conv,
    String? caption,
    int? w,
    int? h,
    AdminMockAbout? about,
  }) async {
    if (size > adminFileMaxBytes) {
      return const NotAllowedFailure();
    }
    final now = ref.read(adminClockProvider)();
    var us = now.microsecondsSinceEpoch;
    while (state.any((e) => e.id == 'u$us')) {
      us++;
    }
    final id = 'u$us';
    final entry = AdminFileEntry(
      id: id,
      dir: AdminFileDir.up,
      name: name,
      size: size,
      state: AdminFileState.sending,
      at: now.millisecondsSinceEpoch,
      conv: conv,
      srcPath: path,
      meta: AdminFileMeta(
        media: w != null ? 'image' : null,
        w: w,
        h: h,
        caption: caption != null && caption.isNotEmpty ? caption : null,
        about: about,
      ),
    );
    state = [...state, entry];
    _mime[id] = mime;
    unawaited(_noteSizes());
    final turn = _pointerTurn;
    final done = Completer<void>();
    _pointerTurn = done.future;
    try {
      await _persist();
      return await _upload(id, turn: turn);
    } finally {
      // Nobody behind this one: keep no chain.
      if (identical(_pointerTurn, done.future)) _pointerTurn = null;
      done.complete(turn);
    }
  }

  /// Stores the Talk row for a chosen video; [sendVideo] with its id sends it.
  String addVideo(VideoSource video, {String? conv, AdminMockAbout? about}) {
    final now = ref.read(adminClockProvider)();
    var us = now.microsecondsSinceEpoch;
    while (state.any((e) => e.id == 'u$us')) {
      us++;
    }
    final id = 'u$us';
    state = [
      ...state,
      AdminFileEntry(
        id: id,
        dir: AdminFileDir.up,
        name: videoFileName(video.name),
        size: video.size,
        state: AdminFileState.sending,
        at: now.millisecondsSinceEpoch,
        conv: conv,
        progress: 0,
        shrinkSrc: video.path,
        meta: AdminFileMeta(
          media: 'video',
          durationMs: video.durationMs,
          about: about,
        ),
      ),
    ];
    _videos[id] = video;
    unawaited(_persist());
    return id;
  }

  /// Shows the Talk row at once, shrinks [video] like the chat (progress on the row), then uploads the result like any file. The shrink failure or a result still over 25 MB removes the row and is returned (nothing sent).
  Future<Failure?> sendVideo(
    VideoSource video, {
    String? conv,
    String? id,
    AdminMockAbout? about,
  }) async {
    final row = id ?? addVideo(video, conv: conv, about: about);
    if (!state.any((e) => e.id == row)) return null;
    final turn = _pointerTurn;
    final done = Completer<void>();
    _pointerTurn = done.future;
    try {
      return await _shrinkAndSend(row, video, conv, turn: turn);
    } finally {
      if (identical(_pointerTurn, done.future)) _pointerTurn = null;
      done.complete(turn);
    }
  }

  Future<Failure?> _shrinkAndSend(
    String id,
    VideoSource video,
    String? conv, {
    Future<void>? turn,
  }) async {
    final gen = _gen;
    final device = ref.read(adminDeviceVideosProvider);
    final transfer = ref.read(adminFileTransferProvider);
    Future<void> discard() async {
      _videos.remove(id);
      await _quiet(() => device.discard(video), 'discard');
    }

    final stall = Completer<Result<PickedFile>?>();
    Timer? timer;
    final unhook = ref.onDispose(() => timer?.cancel());
    void arm() {
      if (!ref.mounted) return;
      timer?.cancel();
      timer = Timer(adminShrinkStall, () {
        stall.complete(null);
        // The phone's cancel has no id: only when no other shrink runs or waits.
        if (ref.mounted &&
            _shrinking == 1 &&
            _queued == 0 &&
            !(ref.exists(sendQueueProvider) &&
                ref.read(sendQueueProvider.notifier).hasVideoToShrink)) {
          unawaited(device.cancelCompression());
        }
      });
    }

    arm();
    _video(id, VideoStage.compressing);
    _shrinking++;
    final work = device.compress(
      // A stalled attempt that ends late must leave the source to the retry.
      VideoSource(
        id: video.id,
        path: video.path,
        name: video.name,
        size: video.size,
        durationMs: video.durationMs,
        width: video.width,
        height: video.height,
        thumbPath: video.thumbPath,
        keepSource: () => stall.isCompleted,
      ),
      onProgress: (f) {
        if (stall.isCompleted) return;
        _set(id, (e) => e.copyWith(progress: f * 0.5));
        _video(id, VideoStage.compressing, f);
        arm();
      },
    );
    final Result<PickedFile>? r;
    try {
      r = await Future.any<Result<PickedFile>?>([work, stall.future]);
    } finally {
      timer?.cancel();
      if (ref.mounted) unhook();
      _shrinking--;
      _videoDone(id);
    }
    if (r == null) {
      // A late result of the stalled shrink is not used.
      unawaited(
        work.then((late) async {
          // A retry writes the same file name: leave it while one runs.
          final retrying =
              ref.mounted &&
              state.any((e) => e.id == id && e.state == AdminFileState.sending);
          if (late case Ok(:final value) when !retrying) {
            await _quiet(() => transfer.deleteFile(value.path), 'delete');
          }
        }),
      );
    }
    if (gen != _gen || !ref.mounted) {
      if (r case Ok(:final value)) {
        await _quiet(() => transfer.deleteFile(value.path), 'delete');
      }
      await discard();
      return const NotAllowedFailure();
    }
    if (r == null) {
      // The source stays for the retry.
      _set(
        id,
        (e) => e.copyWith(state: AdminFileState.failed, clearProgress: true),
      );
      await _persist();
      return const VideoFailedFailure();
    }
    void drop() {
      if (ref.mounted) {
        state = [
          for (final e in state)
            if (e.id != id) e,
        ];
      }
    }

    switch (r) {
      case Err(:final failure):
        if (failure is VideoTooBigFailure) {
          drop();
          await discard();
        } else {
          // The source stays for the retry.
          _set(
            id,
            (e) =>
                e.copyWith(state: AdminFileState.failed, clearProgress: true),
          );
          await _persist();
        }
        return failure;
      case Ok(:final value):
        if (value.size > adminFileMaxBytes) {
          await _quiet(() => transfer.deleteFile(value.path), 'delete');
          drop();
          await discard();
          return const VideoTooBigFailure();
        }
        // From here the folder is kept by the entry's srcPath.
        _videos.remove(id);
        state = [
          for (final e in state)
            e.id == id
                ? AdminFileEntry(
                    id: id,
                    dir: AdminFileDir.up,
                    name: value.name,
                    size: value.size,
                    state: AdminFileState.sending,
                    at: e.at,
                    conv: conv,
                    srcPath: value.path,
                    progress: 0.5,
                    meta: e.meta,
                  )
                : e,
        ];
        _mime[id] = value.mime;
        await _persist();
        return await _upload(id, turn: turn);
    }
  }

  /// Writes the picked photo to the app's file folder and sends it like a file (JPEG). [tag] makes the name unique within one pick.
  Future<Failure?> sendImage(
    PickedImage image, {
    required String tag,
    String? conv,
    String? caption,
    void Function()? onCopied,
    AdminMockAbout? about,
  }) async {
    final gen = _gen;
    final transfer = ref.read(adminFileTransferProvider);
    final us = ref.read(adminClockProvider)().microsecondsSinceEpoch;
    final name = 'IMG_${us}_$tag.${image.extension}';
    String? partial;
    final String path;
    try {
      final target = await ref
          .read(adminDeviceFilesProvider)
          .pathFor('talk-$tag-$us', name);
      partial = target;
      await File(target).writeAsBytes(image.bytes);
      path = target;
    } catch (_) {
      // A half-written copy goes too.
      final left = partial;
      if (left != null) {
        await _quiet(() => transfer.deleteFile(left), 'delete');
      }
      return const NotAllowedFailure();
    }
    // Wiped while the copy was written: it goes too.
    if (gen != _gen || !ref.mounted) {
      await _quiet(() => transfer.deleteFile(path), 'delete');
      return const NotAllowedFailure();
    }
    onCopied?.call();
    // shortcut: the shape comes from the 24 px preview, as the chat's bubble
    // does; the size is that shape at the chat's 1600 px long edge. Read the
    // real pixels if the computer ever needs them exact.
    final shape = pngDimensions(image.preview);
    final long = shape == null ? 0 : max(shape.width, shape.height);
    return send(
      path: path,
      name: name,
      mime: image.contentType,
      size: image.bytes.length,
      conv: conv,
      caption: caption,
      about: about,
      w: shape == null ? null : (shape.width * 1600 / long).round(),
      h: shape == null ? null : (shape.height * 1600 / long).round(),
    );
  }

  Future<Failure?> _upload(String id, {Future<void>? turn}) async {
    final entry = state.where((e) => e.id == id).firstOrNull;
    if (entry == null) return const NotAllowedFailure();
    if (entry.srcPath == null) return const NotAllowedFailure();

    _set(
      id,
      (e) => e.copyWith(
        state: AdminFileState.sending,
        progress: 0,
        waiting: false,
      ),
    );

    final gen = _gen;
    final transfer = ref.read(adminFileTransferProvider);
    final isVideo = entry.meta?.media == 'video';
    if (isVideo) _video(id, VideoStage.sending);
    final r = await transfer.upload(
      srcPath: entry.srcPath!,
      name: entry.name,
      mime: _mime[id] ?? entry.mime ?? 'application/octet-stream',
      conv: entry.conv,
      onProgress: (f) {
        _set(id, (e) => e.copyWith(progress: f));
        if (isVideo) _video(id, VideoStage.sending, f);
      },
    );
    if (isVideo) _videoDone(id);

    if (gen != _gen) {
      if (r case Ok(:final value)) {
        await _quiet(() => transfer.deleteObject(value.path), 'delete');
      }
      return const NotAllowedFailure();
    }

    switch (r) {
      case Err(:final failure):
        // No way out is not the file's fault: it waits and goes again.
        final forNow = _forNow(failure);
        _set(
          id,
          (e) => e.copyWith(
            state: forNow ? null : AdminFileState.failed,
            waiting: forNow,
            clearProgress: true,
            mime: _mime[id],
          ),
        );
        await _persist();
        return forNow ? null : failure;
      case Ok(:final value):
        await turn;
        // A wipe ran while waiting for the files chosen before.
        if (gen != _gen) {
          await _quiet(() => transfer.deleteObject(value.path), 'delete');
          return const NotAllowedFailure();
        }
        final f = await ref.read(adminPanelsProvider.notifier).sendFilePointer({
          // The same id on every try, also after a restart.
          'answer_id': 'a${id.substring(1)}-999999999',
          ...value.toJson(),
          ...?entry.meta?.toJson(),
          // The id after the 'u' is digits only: valid hex, so the computer's line can name this file.
          'fileId': id.substring(1),
        });
        if (f != null && !_arrived.contains(id.substring(1))) {
          final forNow = _forNow(f);
          // The computer may have the first pointer: its file stays while this one waits.
          if (!forNow) {
            await _quiet(() => transfer.deleteObject(value.path), 'delete');
          }
          _set(
            id,
            (e) => e.copyWith(
              state: forNow ? null : AdminFileState.failed,
              waiting: forNow,
              clearProgress: forNow,
              mime: _mime[id],
            ),
          );
          await _persist();
          return forNow ? null : f;
        }
        await _markSent(id, entry.srcPath, video: entry.meta?.media == 'video');
        return null;
    }
  }

  /// True when nothing refused the send: only the way out is missing for now.
  bool _forNow(Failure f) =>
      f is NetworkFailure &&
      (f.retryable || f.reason == 'door' || f.reason == 'rate');

  /// Sends the own files that wait, oldest first; a failed try waits 30 s, doubled up to 5 min.
  Future<void> flushWaiting() async {
    final next = _nextTry;
    if (_flushingWaiting ||
        (next != null && ref.read(adminClockProvider)().isBefore(next))) {
      return;
    }
    _flushingWaiting = true;
    final gen = _gen;
    try {
      final waiting = [
        for (final e in state)
          if (e.dir == AdminFileDir.up && e.waiting && e.srcPath != null) e,
      ]..sort((a, b) => a.at.compareTo(b.at));
      for (final e in waiting) {
        if (_gen != gen || !ref.mounted) return;
        final now = ref.read(adminClockProvider)();
        if (now.millisecondsSinceEpoch - e.at >
            const Duration(days: 29).inMilliseconds) {
          _set(
            e.id,
            (x) => x.copyWith(state: AdminFileState.failed, waiting: false),
          );
          await _persist();
          continue;
        }
        // Its answer was lost but the computer has it: not sent a second time.
        if (_arrived.contains(e.id.substring(1))) {
          await _markSent(e.id, e.srcPath, video: e.meta?.media == 'video');
          continue;
        }
        await _upload(e.id);
        if (_gen != gen || !ref.mounted) return;
        if (state.any((x) => x.id == e.id && x.waiting)) {
          _nextTry = ref.read(adminClockProvider)().add(_retryDelay);
          final doubled = _retryDelay * 2;
          _retryDelay = doubled > const Duration(minutes: 5)
              ? const Duration(minutes: 5)
              : doubled;
          return;
        }
        _retryDelay = const Duration(seconds: 30);
        _nextTry = null;
      }
    } finally {
      _flushingWaiting = false;
    }
  }

  Future<Failure?> retry(String id) async {
    final entry = state.where((e) => e.id == id).firstOrNull;
    if (entry == null) return null;
    final video = _videos[id];
    if (video != null && entry.state == AdminFileState.failed) {
      _set(id, (e) => e.copyWith(state: AdminFileState.sending, progress: 0));
      return await _shrinkAndSend(id, video, entry.conv);
    }
    if (entry.dir == AdminFileDir.up &&
        entry.state == AdminFileState.failed &&
        entry.srcPath != null) {
      return await _upload(id);
    }
    if (entry.dir == AdminFileDir.down &&
        entry.state == AdminFileState.failed &&
        entry.pointer != null) {
      if (await _dropIfOlder(id)) return null;
      _set(id, (e) => e.copyWith(state: AdminFileState.receiving));
      unawaited(_download(id));
      return null;
    }
    return null;
  }

  /// A stored row's shrink source, enough to discard it.
  VideoSource _sourceOf(AdminFileEntry e, String src) => VideoSource(
    id: e.id,
    path: src,
    name: e.name,
    size: 0,
    durationMs: 0,
    width: 0,
    height: 0,
    thumbPath: '',
  );

  /// The thumbnail the picker wrote beside a video's copy.
  String _thumbOf(String path) => '${File(path).parent.path}/thumb.jpg';

  /// The computer has the file: marks it sent and keeps the copy.
  Future<void> _markSent(
    String id,
    String? srcPath, {
    bool video = false,
  }) async {
    _set(
      id,
      (e) => e.copyWith(
        state: AdminFileState.sent,
        waiting: false,
        clearProgress: true,
      ),
    );
    // Keep the sent file inside the admin files folder (Wipe clears it), so its bubble still opens.
    if (srcPath != null) {
      final gen = _gen;
      final transfer = ref.read(adminFileTransferProvider);
      if (video) {
        await _quiet(() => transfer.deleteFile(_thumbOf(srcPath)), 'delete');
      }
      final kept = await transfer.keepSent(srcPath);
      if (gen != _gen) {
        // Wiped meanwhile: the copy made just now goes too.
        if (kept case Ok(:final value)) {
          await _quiet(() => transfer.deleteFile(value), 'delete');
        }
        return;
      }
      if (kept case Ok(:final value)) {
        _set(id, (e) => e.copyWith(localPath: value, clearSrcPath: true));
      } else {
        dev.log('admin files keep failed', name: 'sis.adminFiles');
      }
    }
    await _persist();
  }

  /// The computer refused the approval message [approvalId]: that mock is not approved.
  Future<void> markRefused(String approvalId) async {
    _refused.add(approvalId);
    if (_unapprove()) await _persist();
  }

  /// The computer refused the take-back [line]: that mock stays approved.
  Future<void> markTakeBackRefused(String? conv, String line) async {
    _refusedBack.add((conv, line));
    if (_unapprove()) await _persist();
  }

  /// Applies the computer's refusals; true when an entry changed.
  bool _unapprove() {
    bool refused(AdminFileEntry e) =>
        e.approved && _refused.contains(e.approvalId);
    bool refusedBack(AdminFileEntry e) =>
        e.mock != null &&
        e.takeBack != AdminTakeBack.none &&
        _refusedBack.contains((
          e.conv,
          adminMockTakeBackText(e.mock!, e.version),
        ));
    if (!state.any(refused) && !state.any(refusedBack)) return false;
    state = [
      for (final e in state)
        refused(e)
            ? e.copyWith(approved: false)
            : refusedBack(e)
            ? e.copyWith(approved: true, takeBack: AdminTakeBack.none)
            : e,
    ];
    return true;
  }

  /// Remembers that the owner approved this mock version (kept with the entry, so it survives a restart).
  Future<void> markApproved(String id, {String? approvalId}) async {
    _refused.remove(approvalId);
    _set(
      id,
      (e) => e.copyWith(
        approved: true,
        takeBack: AdminTakeBack.none,
        approvalId: approvalId,
      ),
    );
    await _persist();
  }

  /// Marks an approved mock version as taken back: listed if it was already listed, otherwise sent. Saved with the entry.
  Future<void> markTakenBack(String id, {required bool listed}) async {
    // A resend uses the same words: its old refusal is over.
    for (final e in state) {
      if (e.id == id && e.mock != null) {
        _refusedBack.remove((
          e.conv,
          adminMockTakeBackText(e.mock!, e.version),
        ));
      }
    }
    _set(
      id,
      (e) => e.copyWith(
        approved: false,
        takeBack: listed ? AdminTakeBack.listed : AdminTakeBack.sent,
      ),
    );
    await _persist();
  }

  /// Applies the server's listed mock versions to every entry. Saves only if an entry changed.
  Future<void> settleTakenBack(
    Map<int, int> listed, [
    Map<int, int> takenBack = const {},
    Set<String> takenBackIds = const {},
  ]) async {
    if (!ref.mounted) return;
    final next = [
      for (final e in state)
        adminMockSettle(e, listed, takenBack, takenBackIds),
    ];
    var same = true;
    for (var i = 0; i < next.length; i++) {
      if (!identical(next[i], state[i])) {
        same = false;
        break;
      }
    }
    if (same) return;
    state = next;
    await _persist();
  }

  /// The kept file of [id], downloading it first when it is not on this phone yet (a download already running is waited for). Null when there is no such file, no way to fetch it, or the download failed.
  Future<String?> localPathFor(String id) async {
    AdminFileEntry? find() => state.where((x) => x.id == id).firstOrNull;
    final first = find();
    if (first == null) return null;
    if (first.state == AdminFileState.ready) return first.localPath;
    if (first.pointer == null) return null;
    if (_running.contains(id)) {
      // shortcut: polls every 200 ms, fine for one file; use a completer map if many callers wait.
      while (_running.contains(id)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!ref.mounted) return null;
      }
    } else {
      await _download(id);
    }
    final done = find();
    return done?.state == AdminFileState.ready ? done?.localPath : null;
  }

  /// [bridgeUid] comes from the sealed snapshot only; a file whose path is not under it is dropped, and with no [bridgeUid] (old computer) files need an update.
  /// A file of the owner follows its message into another conversation.
  Future<void> ingest(
    List<AdminItem> items, {
    String? bridgeUid,
    Set<String> arrived = const {},
    Map<String, String> lineConvs = const {},
  }) async {
    final gen = _gen; // a wipe during any wait ends this intake
    final now = ref.read(adminClockProvider)();
    _noteUid(bridgeUid);
    _arrived.addAll(arrived);
    // A send that looked failed (its answer was lost) but the computer has the file.
    for (final e in [...state]) {
      if (e.dir == AdminFileDir.up &&
          (e.state == AdminFileState.failed || e.waiting) &&
          arrived.contains(e.id.substring(1))) {
        await _markSent(e.id, e.srcPath, video: e.meta?.media == 'video');
        if (gen != _gen) return;
      }
    }
    final added = <AdminFileEntry>[];
    for (final item in items) {
      if (item.kind != 'file' || item.removed) continue;
      if (_replaced.containsKey(item.id)) continue;
      final old = state.where((e) => e.id == item.id).firstOrNull;
      // An update-needed entry (the pointer came before the bridge uid) is replaced by a later, valid pointer.
      final replace =
          old != null &&
          old.state == AdminFileState.updateNeeded &&
          bridgeUid != null &&
          !AdminFilePointer.isNewerVersion(item.fields);
      // A sent own file without its local copy is fetched again by this pointer.
      final lost =
          old != null &&
          old.dir == AdminFileDir.up &&
          old.state == AdminFileState.sent &&
          old.localPath == null;
      if ((old != null && !replace && !lost) ||
          added.any((e) => e.id == item.id)) {
        continue;
      }
      if (bridgeUid == null || AdminFilePointer.isNewerVersion(item.fields)) {
        if (lost) continue;
        added.add(
          AdminFileEntry(
            id: item.id,
            dir: AdminFileDir.down,
            name: '',
            size: 0,
            state: AdminFileState.updateNeeded,
            at: now.millisecondsSinceEpoch,
          ),
        );
        continue;
      }
      final p = AdminFilePointer.tryParse(item.fields, AdminFileDir.down);
      if (p == null || !adminDownPathOk(p.path, bridgeUid: bridgeUid)) continue;
      final exp = adminFileExpiry(p.exp, now);
      if (exp == AdminFileExp.tooFar) continue;
      if (exp == AdminFileExp.expired) {
        if (lost) continue;
        added.add(
          AdminFileEntry(
            id: item.id,
            dir: AdminFileDir.down,
            name: p.name,
            size: p.size,
            state: AdminFileState.expired,
            at: now.millisecondsSinceEpoch,
            conv: p.conv,
          ),
        );
      } else {
        // The picked copy must not stay behind the replaced entry.
        final src = lost ? old.srcPath : null;
        if (src != null) {
          await _quiet(
            () => ref.read(adminFileTransferProvider).deleteFile(src),
            'delete',
          );
          if (gen != _gen) return;
        }
        added.add(
          AdminFileEntry(
            id: item.id,
            dir: AdminFileDir.down,
            name: p.name,
            size: p.size,
            state: AdminFileState.receiving,
            at: now.millisecondsSinceEpoch,
            conv: p.conv,
            pointer: p,
            meta: p.meta.isEmpty ? null : p.meta,
            preview: p.preview,
            mock: p.mock,
            mockName: p.mockName,
            version: p.version,
            seq: item.seq,
          ),
        );
      }
    }
    bool moved = false;
    if (added.isNotEmpty) {
      state = [
        for (final e in state)
          if (!added.any((a) => a.id == e.id)) e,
        ...added,
      ];
    }
    for (final e in state) {
      if (e.id.startsWith('u') &&
          e.state != AdminFileState.sending &&
          lineConvs.containsKey(e.id.substring(1))) {
        final newConv = lineConvs[e.id.substring(1)];
        if (newConv != null && newConv != e.conv) {
          state = [
            for (final other in state)
              if (other.id == e.id) other.copyWith(conv: newConv) else other,
          ];
          moved = true;
        }
      }
    }
    if (added.isEmpty && !moved) return;
    await _persist();
    for (final e in added) {
      if (gen != _gen) return;
      if (e.state == AdminFileState.receiving) {
        await _download(e.id, knownUid: bridgeUid);
      }
    }
  }

  /// A new mock version is ready: a delta is merged onto the current version, a full push is checked; any failure drops the new entry and keeps the old version (the open mock shows the failed line). Success replaces the older versions.
  Future<void> _settleMock(String id) async {
    final fresh = state.where((e) => e.id == id).firstOrNull;
    final n = fresh?.mock;
    final zip = fresh?.localPath;
    if (fresh == null || n == null || zip == null) return;
    final olds =
        state
            .where(
              (e) =>
                  e.id != id &&
                  e.isMock &&
                  e.mock == n &&
                  e.localPath != null &&
                  e.state == AdminFileState.ready,
            )
            .toList()
          ..sort((a, b) => _sentAfter(a, b) ? -1 : (_sentAfter(b, a) ? 1 : 0));
    final cur = olds.firstOrNull;
    final updater = ref.read(mockUpdaterProvider);
    // A push sent before one that is already ready never replaces it.
    if (_newerReady(fresh)) {
      _tombstone(fresh);
      await _dropEntry(id);
      return;
    }
    // A full push that carries a version never replaces a newer or equal one;
    // one without a version always replaces.
    if (cur != null &&
        fresh.version != null &&
        fresh.version! <= (cur.version ?? 0)) {
      _tombstone(fresh);
      await _dropEntry(id);
      return;
    }
    if (cur != null && !await updater.checkFull(zip)) {
      await _dropEntry(id);
      _emit(MockUpdateEvent(n, MockUpdateKind.failed));
      return;
    }
    await _dropOlderMocks(id);
    if (cur != null) _emit(MockUpdateEvent(n, MockUpdateKind.updated, id));
  }

  /// A delta stays pending (receiving, nothing stored on the entry) until it is
  /// merged. Merges of one mock number run one at a time.
  Future<void> _settleDelta(String id, String zip) {
    final n = state.where((e) => e.id == id).firstOrNull?.mock;
    if (n == null) {
      return _dropDelta(id, zip);
    }
    final next = (_mergeTail[n] ?? Future<void>.value()).then(
      (_) => _mergeDelta(id, n, zip),
    );
    _mergeTail[n] = next;
    return next.whenComplete(() {
      if (identical(_mergeTail[n], next)) _mergeTail.remove(n);
    });
  }

  /// Removes the pending delta entry [id] and deletes its zip.
  Future<void> _dropDelta(String id, String zip) async {
    if (ref.mounted) {
      state = [
        for (final x in state)
          if (x.id != id) x,
      ];
    }
    await _quiet(
      () => ref.read(adminFileTransferProvider).deleteFile(zip),
      'delete',
    );
  }

  Future<void> _mergeDelta(String id, int n, String zip) async {
    final gen = _gen;
    try {
      final fresh = state.where((e) => e.id == id).firstOrNull;
      final base = fresh?.pointer?.base;
      if (fresh == null || base == null) {
        await _dropDelta(id, zip);
        return;
      }
      final cur =
          (state
                  .where(
                    (e) =>
                        e.id != id &&
                        e.isMock &&
                        e.mock == n &&
                        e.localPath != null &&
                        e.state == AdminFileState.ready,
                  )
                  .toList()
                ..sort((a, b) => b.at.compareTo(a.at)))
              .firstOrNull;
      if (cur != null && (fresh.version ?? 0) <= (cur.version ?? 0)) {
        _tombstone(fresh);
        await _dropDelta(id, zip); // old news, no message
        return;
      }
      final updater = ref.read(mockUpdaterProvider);
      final merged = cur == null
          ? null
          : await updater.mergeDelta(
              currentZip: cur.localPath!,
              deltaZip: zip,
              base: base,
            );
      // The merged zip must pass the same checks as an open (zip size included).
      final good = merged != null && await updater.checkFull(merged);
      if (gen != _gen || !ref.mounted) {
        if (merged != null) {
          await _quiet(
            () => ref.read(adminFileTransferProvider).deleteFile(merged),
            'delete',
          );
        }
        await _quiet(
          () => ref.read(adminFileTransferProvider).deleteFile(zip),
          'delete',
        );
        return;
      }
      if (!good) {
        if (merged != null) {
          await _quiet(
            () => ref.read(adminFileTransferProvider).deleteFile(merged),
            'delete',
          );
        }
        await _dropDelta(id, zip);
        _emit(MockUpdateEvent(n, MockUpdateKind.failed));
        return;
      }
      _set(
        id,
        (x) => x.copyWith(
          state: AdminFileState.ready,
          localPath: merged,
          clearPointer: true,
          clearProgress: true,
        ),
      );
      await _quiet(
        () => ref.read(adminFileTransferProvider).deleteFile(zip),
        'delete',
      );
      await _dropOlderMocks(id);
      _emit(MockUpdateEvent(n, MockUpdateKind.updated, id));
    } catch (e) {
      dev.log('mock merge failed: ${e.runtimeType}', name: 'sis.adminFiles');
      await _dropDelta(id, zip);
      _emit(MockUpdateEvent(n, MockUpdateKind.failed));
    }
  }

  /// Removes the entry [id] and its stored zip.
  Future<void> _dropEntry(String id) async {
    final e = state.where((x) => x.id == id).firstOrNull;
    state = [
      for (final x in state)
        if (x.id != id) x,
    ];
    final path = e?.localPath;
    if (path != null) {
      await _quiet(
        () => ref.read(adminFileTransferProvider).deleteFile(path),
        'delete',
      );
    }
  }

  void _emit(MockUpdateEvent e) {
    if (ref.mounted) ref.read(adminMockUpdateProvider.notifier).emit(e);
  }

  /// True when [a] was sent after [b]: by the push's send order when both are
  /// known and differ, otherwise by when this phone first saw them.
  bool _sentAfter(AdminFileEntry a, AdminFileEntry b) => adminSentAfter(a, b);

  /// A ready entry of the same mock that was sent after [e] exists.
  bool _newerReady(AdminFileEntry e) => state.any(
    (o) =>
        o.id != e.id &&
        o.isMock &&
        o.mock == e.mock &&
        o.state == AdminFileState.ready &&
        o.localPath != null &&
        _sentAfter(o, e),
  );

  /// A not yet received mock that an already ready one outdates is removed
  /// without a download. True when it was removed.
  Future<bool> _dropIfOlder(String id) async {
    final e = state.where((x) => x.id == id).firstOrNull;
    if (e == null || !e.isMock || e.pointer?.base != null || !_newerReady(e)) {
      return false;
    }
    _tombstone(e);
    state = [
      for (final x in state)
        if (x.id != id) x,
    ];
    await _persist();
    return true;
  }

  /// A mock with the same number replaces the older ones: their entries and stored zips go.
  Future<void> _dropOlderMocks(String id) async {
    final fresh = state.where((e) => e.id == id).firstOrNull;
    final n = fresh?.mock;
    if (fresh == null || n == null) return;
    final older = state
        // A delta still waiting for its merge is not older: it merges next.
        .where(
          (e) =>
              e.id != id &&
              e.isMock &&
              e.mock == n &&
              e.pointer?.base == null &&
              !_sentAfter(e, fresh),
        )
        .toList();
    if (older.isEmpty) return;
    state = [
      for (final e in state)
        if (!older.any((o) => o.id == e.id)) e,
    ];
    older.forEach(_tombstone);
    for (final o in older) {
      final path = o.localPath;
      if (path != null) {
        await _quiet(
          () => ref.read(adminFileTransferProvider).deleteFile(path),
          'delete',
        );
      }
    }
  }

  /// Deletes the mock [id]: its stored zip and its entry, nothing else.
  Future<void> deleteMock(String id) async {
    final entry = state.where((e) => e.id == id && e.isMock).firstOrNull;
    if (entry == null) return;
    state = [
      for (final e in state)
        if (e.id != id) e,
    ];
    final path = entry.localPath;
    if (path != null) {
      await _quiet(
        () => ref.read(adminFileTransferProvider).deleteFile(path),
        'delete',
      );
    }
    await _persist();
  }

  Future<void> wipe() async {
    _gen++;
    _retryTimer?.cancel();
    _retryStep = 0;
    // First of all: a transfer that fails from here on must not be tried again.
    countAdminWipe(ref.read(adminFileTransferProvider));
    final old = state;
    state = const [];
    _mime.clear();
    _arrived.clear();
    _running.clear();
    _replaced.clear();
    _publishReplaced();
    Object? firstError;
    StackTrace? firstStack;
    Future<void> step(Future<void> Function() f) async {
      try {
        await f();
      } catch (e, s) {
        firstError ??= e;
        firstStack ??= s;
      }
    }

    // Right after a start the list in memory is still empty: the stored one is the only record.
    var stored = const <AdminFileEntry>[];
    await step(() async {
      stored = await ref.read(adminFileStoreProvider).load();
    });
    final unlisted = stored.where((s) => !old.any((o) => o.id == s.id));
    for (final entry in [...old, ...unlisted]) {
      if (entry.shrinkSrc != null) {
        await step(
          () => ref
              .read(deviceVideosProvider)
              .discard(_sourceOf(entry, entry.shrinkSrc!)),
        );
      }
      if (entry.srcPath != null) {
        await step(
          () => ref.read(adminFileTransferProvider).deleteFile(entry.srcPath!),
        );
      }
      if (entry.meta?.media == 'video' && entry.srcPath != null) {
        await step(
          () => ref
              .read(adminFileTransferProvider)
              .deleteFile(_thumbOf(entry.srcPath!)),
        );
      }
      if (entry.localPath != null) {
        await step(
          () =>
              ref.read(adminFileTransferProvider).deleteFile(entry.localPath!),
        );
      }
    }
    for (final v in _videos.values.toList()) {
      await step(() => ref.read(deviceVideosProvider).discard(v));
    }
    _videos.clear();
    await step(() => ref.read(adminFileTransferProvider).wipe());
    await step(() => ref.read(adminFileStoreProvider).clear());
    // Whatever the list said: the folder only Admin Panels write to goes whole.
    // Last: it needs no record, and the record clear keeps its place.
    await step(ref.read(adminCopiesClearProvider));
    await step(ref.read(adminCaptureClearProvider));
    if (firstError != null) Error.throwWithStackTrace(firstError!, firstStack!);
  }

  String? _bridgeUidNow() =>
      ref.read(adminPanelsProvider).snapshot.dashboard?.bridgeUid ?? _hintUid;

  void _noteUid(String? uid) {
    if (uid == null) return;
    _hintUid = uid;
    final w = _uidWaiter;
    if (w != null && !w.isCompleted) w.complete(uid);
  }

  /// The bridge uid from the sealed snapshot. If it is not known yet, waits for it
  /// at most [adminFileUidWait] (null then). Callers that ask while a wait runs
  /// share it; a call after a timeout starts a new wait.
  Future<String?> _awaitBridgeUid() {
    final known = _bridgeUidNow();
    if (known != null) return Future.value(known);
    return _uidWait ??= _waitForUid();
  }

  Future<String?> _waitForUid() async {
    final done = _uidWaiter = Completer<String?>();
    final sub = ref.container.listen(adminPanelsProvider, (_, _) {
      final u = _bridgeUidNow();
      if (u != null && !done.isCompleted) done.complete(u);
    });
    try {
      return await done.future.timeout(adminFileUidWait, onTimeout: () => null);
    } finally {
      sub.close();
      _uidWaiter = null;
      _uidWait = null;
    }
  }

  /// After a wait timed out: when the uid shows up, the downloads that waited for it start again.
  void _retryWhenUidKnown(String id) {
    _waitingUid.add(id);
    // ref.container: the panels controller reads this provider, so a ref.listen back would be a cycle.
    _uidSub ??= ref.container.listen(adminPanelsProvider, (_, _) {
      if (_bridgeUidNow() == null) return;
      _uidSub?.close();
      _uidSub = null;
      final ids = _waitingUid.toList();
      _waitingUid.clear();
      for (final w in ids) {
        final e = state.where((x) => x.id == w).firstOrNull;
        if (e != null &&
            e.state == AdminFileState.failed &&
            e.pointer != null) {
          _set(w, (x) => x.copyWith(state: AdminFileState.receiving));
          unawaited(_download(w));
        }
      }
    });
  }

  /// Failed downloads run again when the direct way is back, then after growing pauses.
  void _retryLater() {
    _connSub ??= ref.container.listen(
      adminPanelsProvider.select((s) => s.conn),
      (_, next) {
        if (next == AdminConn.direct) {
          _retryTimer?.cancel();
          _retryStep = 0;
          unawaited(_retryFailed());
        } else if (next != AdminConn.connecting) {
          _retryTimer?.cancel();
          // No direct way now: what failed to download waits for it.
          for (final e in state) {
            if (e.dir == AdminFileDir.down &&
                e.state == AdminFileState.failed &&
                e.pointer != null) {
              _set(e.id, (x) => x.copyWith(waits: true));
            }
          }
        }
      },
    );
    if (!ref.read(appVisibleProvider)) return;
    if (_retryTimer?.isActive ?? false) return;
    if (ref.read(adminPanelsProvider).conn != AdminConn.direct) return;
    final wait = _retryWaits[min(_retryStep, _retryWaits.length - 1)];
    _retryTimer = Timer(Duration(seconds: wait), () {
      _retryStep++;
      unawaited(_retryFailed());
    });
  }

  /// One failed download after the other.
  Future<void> _retryFailed() async {
    final gen = _gen;
    final ids = [
      for (final e in state)
        if (e.dir == AdminFileDir.down &&
            e.state == AdminFileState.failed &&
            e.pointer != null)
          e.id,
    ];
    for (final id in ids) {
      if (!ref.mounted || gen != _gen) return;
      if (!ref.read(appVisibleProvider)) return;
      if (await _dropIfOlder(id)) continue;
      await _download(id);
    }
  }

  /// [knownUid]: the bridge uid the caller already has (ingest); without it the
  /// download waits for the snapshot's uid.
  /// [waited]: the caller has already waited for the uid; do not wait again.
  Future<void> _download(
    String id, {
    String? knownUid,
    bool waited = false,
  }) async {
    if (!_running.add(id)) return;
    final gen = _gen;
    try {
      final e = state.where((x) => x.id == id).firstOrNull;
      final p = e?.pointer;
      if (e == null || p == null) return;
      _set(
        id,
        (x) => x.copyWith(
          state: AdminFileState.receiving,
          progress: 0,
          waits: false,
        ),
      );
      final uid = knownUid ?? (waited ? null : await _awaitBridgeUid());
      if (gen != _gen) return;
      if (uid == null) {
        // Not an error of the file: it starts again when the uid is known.
        dev.log(
          'admin files download waits: no_bridge_uid',
          name: 'sis.adminFiles',
        );
        _set(
          id,
          (x) => x.copyWith(
            state: AdminFileState.failed,
            clearProgress: true,
            waits: true,
          ),
        );
        _retryWhenUidKnown(id);
        await _persist();
        return;
      }
      final r = await ref
          .read(adminFileTransferProvider)
          .receive(
            p,
            bridgeUid: uid,
            onProgress: (f) => _set(id, (x) => x.copyWith(progress: f)),
          );
      if (gen != _gen) {
        // A wipe ran while the file was coming in: the plaintext must not stay.
        if (r case Ok(:final value)) {
          await _quiet(
            () => ref.read(adminFileTransferProvider).deleteFile(value),
            'delete',
          );
        }
        return;
      }
      switch (r) {
        case Ok(:final value):
          _retryStep = 0;
          if (p.base != null) {
            _set(id, (x) => x.copyWith(progress: 1));
            await _settleDelta(id, value);
          } else {
            _set(
              id,
              (x) => x.copyWith(
                state: AdminFileState.ready,
                localPath: value,
                clearPointer: true,
                clearProgress: true,
              ),
            );
            await _settleMock(id);
          }
        case Err(:final failure):
          final reason = switch (failure) {
            NetworkFailure(:final reason) => reason,
            NotAllowedFailure(:final reason) => reason,
            _ => null,
          };
          dev.log(
            'admin files download failed: ${failure.runtimeType} ${reason ?? '-'}',
            name: 'sis.adminFiles',
          );
          // Gone for good: the pointer goes, so nothing asks for it again.
          final gone = reason == 'gone';
          _set(
            id,
            (x) => x.copyWith(
              state: AdminFileState.failed,
              clearProgress: true,
              clearPointer: gone,
              gone: gone,
              waits: reason == 'no_direct',
            ),
          );
          if (!gone) _retryLater();
      }
      await _persist();
    } finally {
      _running.remove(id);
    }
  }
}

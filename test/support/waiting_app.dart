import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/domain/voice.dart';

import 'waiting_server.dart';
import 'file_fakes.dart';
import 'video_fakes.dart';
import 'memory_send_queue_store.dart';
import 'held_send_chat.dart';

import 'package:sis/features/chat/application/send_limits.dart';

/// A signed‑in session that always allows the user.
class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);

  void emit(SessionState s) => state = AsyncData(s);
}

/// Shrinks a video immediately and deletes the source file.
class ShrinksAtOnce extends DeviceVideosFake {
  ShrinksAtOnce(this.root);
  final String root;
  Completer<void>? gate;
  int shrinks = 0;

  @override
  Future<Result<PickedFile>> compress(
    VideoSource source, {
    void Function(double fraction)? onProgress,
  }) async {
    shrinks++;
    await gate?.future;
    final out = File('$root/${source.id}.mp4')..writeAsStringSync('mp4');
    // Like the real one: the source stays when the caller asks to keep it.
    final keep = source.keepSource?.call() ?? false;
    if (!keep && File(source.path).existsSync()) File(source.path).deleteSync();
    return Ok(
      PickedFile(
        id: source.id,
        path: out.path,
        name: videoFileName(source.name),
        mime: videoMime,
        size: 3,
        durationMs: source.durationMs,
        thumbPath: source.thumbPath,
      ),
    );
  }
}

/// One phone whose disk and saved list outlive an app kill.
class WaitingApp {
  WaitingApp(this.t, this.dir);
  final WidgetTester t;
  final Directory dir;

  final server = WaitingServer();
  final store = MemorySendQueueStore();

  /// How long the phone's disk takes; set before [start].
  Duration diskLatency = const Duration(milliseconds: 2);

  late final files = DeviceFilesFake(
    onDisk: true,
    root: '${dir.path}/kept',
    latency: diskLatency,
  );

  late final videos = ShrinksAtOnce(dir.path);
  late final chat = WaitingChat(server);

  late ProviderContainer c;

  /// How the app renews an expired sign-in; set before [start].
  Future<void> Function()? renew;

  void session(SessionState s) =>
      (c.read(sessionControllerProvider.notifier) as _SignedIn).emit(s);

  SendQueueController get queue => c.read(sendQueueProvider.notifier);
  DraftsController get drafts => c.read(draftsProvider.notifier);

  List<Message> waiting([String chat = 'c1']) =>
      c.read(sendQueueProvider)[chat] ?? const [];

  List<String> ids([String chat = 'c1']) => [
    for (final m in waiting(chat)) m.id,
  ];

  Future<void> start() async {
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: store, videos: videos),
        chatRepositoryProvider.overrideWithValue(chat),
        chatFileRepositoryProvider.overrideWithValue(WaitingFiles(server)),
        deviceFilesProvider.overrideWithValue(files),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        renewSignInProvider.overrideWithValue(renew),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await hop();
  }

  /// Frames plus real time: the disk answers a little late.
  Future<void> hop() async {
    for (var i = 0; i < 4; i++) {
      for (var j = 0; j < 5; j++) {
        await t.pump(const Duration(milliseconds: 5));
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    for (var j = 0; j < 5; j++) {
      await t.pump(const Duration(milliseconds: 5));
    }
  }

  Future<void> kill() async {
    c.dispose();
    await hop();
  }

  String onDisk(String name) {
    final f = File('${dir.path}/$name')..writeAsStringSync('x');
    return f.path;
  }

  void addText(String body, {String chat = 'c1'}) =>
      queue.enqueue(chat, body: body);

  void addPhoto({String chat = 'c1', String body = ''}) =>
      queue.enqueuePhotos(chat, [
        PickedImage(
          bytes: Uint8List.fromList([1, 2, 3]),
          contentType: 'image/png',
          extension: 'png',
        ),
      ], body: body);

  void addVideo(String id, {String chat = 'c1'}) => queue.enqueueVideo(
    chat,
    VideoSource(
      id: id,
      path: onDisk('$id.mov'),
      name: 'Beach day.mov',
      size: 3,
      durationMs: 41000,
      width: 1920,
      height: 1080,
      thumbPath: onDisk('$id.jpg'),
    ),
  );

  void addFile(String id, {String chat = 'c1'}) => queue.enqueueFile(
    chat,
    PickedFile(
      id: id,
      path: onDisk('$id.pdf'),
      name: 'Cabin booking.pdf',
      mime: 'application/pdf',
      size: 1,
    ),
  );

  void addVoice(String id, {String chat = 'c1'}) => queue.enqueueFile(
    chat,
    PickedFile(
      id: id,
      path: onDisk('$id.m4a'),
      name: 'Voice.m4a',
      mime: voiceMime,
      size: 1,
      durationMs: 2000,
    ),
  );

  /// Adds messages one by one while the server holds its answers (a photo
  /// joins the list only once its copy is saved), then lets it answer; their
  /// ids, in order.
  Future<List<String>> addAll(List<void Function()> adds) async {
    final real = server.answer;
    final gate = Completer<void>();
    server.answer = (x) async {
      await gate.future;
      return await real?.call(x);
    };
    for (final add in adds) {
      add();
      await hop();
    }
    final all = ids();
    expect(all, hasLength(adds.length), reason: 'not all are listed');
    server.answer = real;
    gate.complete();
    await hop();
    return all;
  }

  /// A text, a photo, a video, a file and a voice message, in that order.
  Future<List<String>> addFive() => addAll([
    () => addText('hello'),
    () => addPhoto(body: 'caption'),
    () => addVideo('v1'),
    () => addFile('f1'),
    () => addVoice('a1'),
  ]);

  /// The kept copies of photos on this phone.
  List<File> keptPhotos() {
    final d = Directory(files.root);
    return d.existsSync()
        ? d.listSync(recursive: true).whereType<File>().toList()
        : [];
  }

  /// What the phone still needs for message [id] of [all] (the order of addFive) but has lost; null when nothing is missing.
  String? lost(List<String> all, String id) {
    switch (all.indexOf(id)) {
      case 1:
        return keptPhotos().isEmpty ? 'the kept photo' : null;
      case 2:
        return File('${dir.path}/v1.mp4').existsSync() ||
                File('${dir.path}/v1.mov').existsSync()
            ? null
            : 'the kept video';
      case 3:
        return File('${dir.path}/f1.pdf').existsSync() ? null : 'the file';
      case 4:
        return File('${dir.path}/a1.m4a').existsSync()
            ? null
            : 'the voice recording';
      default:
        return null;
    }
  }

  /// Every message of [all] the server has not stored is still waiting, in order, with its kept file.
  void expectNothingLost(List<String> all, String when) {
    final open = [
      for (final id in all)
        if (!server.accepted.contains(id)) id,
    ];
    expect(
      [
        for (final id in ids())
          if (open.contains(id)) id,
      ],
      open,
      reason: '$when: waiting messages were lost',
    );
    for (final id in open) {
      expect(
        lost(all, id),
        isNull,
        reason: '$when: gone from the phone before it was sent',
      );
    }
  }
}

// test/features/chat/send_once_moved_folder_test.dart
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/video.dart';

import 'data/store/store_harness.dart';
import '../../support/held_image_chat.dart';
import '../../support/file_fakes.dart';
import '../../support/video_fakes.dart';

const _channel = MethodChannel('plugins.flutter.io/path_provider');

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
}

Future<void> until(bool Function() done, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

const _wait = Duration(seconds: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late StoreHarness h;
  late DriftMessageStore db;
  late DriftSendQueueStore store;
  late Directory app; // the app's own folder, as the phone names it today

  String temp() => '${app.path}/tmp';
  String support() => '${app.path}/Library/Application Support';

  void folders() => messenger.setMockMethodCallHandler(_channel, (call) async {
    return switch (call.method) {
      'getTemporaryDirectory' => temp(),
      'getApplicationSupportDirectory' => support(),
      'getApplicationDocumentsDirectory' => '${app.path}/Documents',
      _ => null,
    };
  });

  setUp(() async {
    h = await StoreHarness.create();
    db = h.open(owner: 'u1', key: await h.newKey());
    addTearDown(db.close);
    store = DriftSendQueueStore(db);
    app = Directory('${h.dir.path}/Application/AAAA')
      ..createSync(recursive: true);
    folders();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  String kept(String path) =>
      (File(path)
            ..createSync(recursive: true)
            ..writeAsStringSync('x'))
          .path;

  /// One waiting photo, video and file, each with a caption.
  Future<void> saveThree() => store.save('u1', [
    QueuedRecord(
      id: 'p1',
      conversationId: 'c1',
      createdAt: DateTime(2026, 10, 12, 9, 0, 1),
      body: 'photo words',
      photo: QueuedPhoto(
        file: PickedFile(
          id: 'p1',
          path: kept('${support()}/kept/p1/p.png'),
          name: 'p.png',
          mime: 'image/png',
          size: 1,
        ),
      ),
    ),
    QueuedRecord(
      id: 'v1',
      conversationId: 'c1',
      createdAt: DateTime(2026, 10, 12, 9, 0, 2),
      body: 'video words',
      video: VideoSource(
        id: 'v1',
        path: kept('${temp()}/v1.mp4'),
        name: 'v.mp4',
        size: 1,
        durationMs: 1000,
        width: 10,
        height: 10,
        thumbPath: kept('${temp()}/v1.jpg'),
      ),
    ),
    QueuedRecord(
      id: 'f1',
      conversationId: 'c1',
      createdAt: DateTime(2026, 10, 12, 9, 0, 3),
      body: 'file words',
      file: PickedFile(
        id: 'f1',
        path: kept('${support()}/kept/f1/f.bin'),
        name: 'f.bin',
        mime: 'application/octet-stream',
        size: 1,
      ),
    ),
  ]);

  /// The update: the same content, under a new absolute path.
  void updateApp() {
    app = app.renameSync('${h.dir.path}/Application/BBBB');
    folders();
  }

  Future<
    ({
      ProviderContainer c,
      HeldImageChat chat,
      FileRepoFake files,
      DeviceVideosFake videos,
    })
  >
  start() async {
    final chat = HeldImageChat();
    final files = FileRepoFake();
    final videos = DeviceVideosFake();
    final c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: store, videos: videos),
        messageStoreProvider.overrideWithValue(db),
        chatRepositoryProvider.overrideWithValue(chat),
        chatFileRepositoryProvider.overrideWithValue(files),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: support()),
        ),
        sessionControllerProvider.overrideWith(_Session.new),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    return (c: c, chat: chat, files: files, videos: videos);
  }

  test(
    'after the folder moved each waiting item goes out exactly once',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await saveThree();
      updateApp();
      final a = await start();

      await until(() => a.chat.asked.isNotEmpty, 'photo');
      expect(a.chat.asked[0].image.id, 'p1');
      expect(a.chat.asked[0].conversationId, 'c1');
      expect(a.chat.asked[0].body, 'photo words');
      a.chat.ok(0);

      await until(() => a.videos.compressions.isNotEmpty, 'video');
      expect(a.videos.compressions[0].source.id, 'v1');
      expect(a.videos.compressions[0].source.path, '${temp()}/v1.mp4');
      a.videos.compressOk(0);
      await until(() => a.files.sends.length == 1, 'video upload');
      expect(a.files.sends[0].file.id, 'v1');
      a.files.sendOk(0);

      await until(() => a.files.sends.length == 2, 'file');
      expect(a.files.sends[1].file.id, 'f1');
      expect(a.files.sends[1].file.path, '${support()}/kept/f1/f.bin');
      a.files.sendOk(1);

      await until(
        () => (a.c.read(sendQueueProvider)['c1'] ?? const []).isEmpty,
        'empty',
      );
      await Future<void>.delayed(_wait);
      expect(a.chat.asked, hasLength(1));
      expect(a.videos.compressions, hasLength(1));
      expect(a.files.sends, hasLength(2));
      expect(await store.load('u1'), isEmpty);

      a.c.dispose();
      final b = await start();
      await Future<void>.delayed(_wait);
      expect(b.chat.asked, isEmpty);
      expect(b.videos.compressions, isEmpty);
      expect(b.files.sends, isEmpty);
      b.c.dispose();
      debugDefaultTargetPlatformOverride = null;
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

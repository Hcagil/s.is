// The app folder gets another absolute path (an iPhone app update): waiting
// photos, videos and files are still found, keep their caption, and signing
// out deletes them at the new place. Real DriftSendQueueStore.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/video.dart';

import 'store_harness.dart';

const _channel = MethodChannel('plugins.flutter.io/path_provider');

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

  /// Where the four kept files are now.
  List<String> pathsNow() => [
    '${support()}/kept/p1/p.png',
    '${temp()}/v1.mp4',
    '${temp()}/v1.jpg',
    '${support()}/kept/f1/f.bin',
  ];

  /// The paths [rs] names, in the same order as [pathsNow].
  List<String> pathsOf(List<QueuedRecord> rs) => [
    for (final r in rs) ...[
      if (r.photo != null) r.photo!.file.path,
      if (r.video != null) r.video!.path,
      if (r.video != null) r.video!.thumbPath,
      if (r.file != null) r.file!.path,
    ],
  ];

  group('iPhone: the app folder has a new path after an update', () {
    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await saveThree();
      updateApp();
      for (final p in pathsNow()) {
        expect(File(p).existsSync(), isTrue, reason: 'fixture');
      }
    });

    test(
      'the next start finds all three, at the new place, with their captions',
      () async {
        final back = await store.load('u1');
        expect([for (final r in back) r.id], ['p1', 'v1', 'f1']);
        expect(pathsOf(back), pathsNow());
        expect(
          [for (final r in back) r.body],
          ['photo words', 'video words', 'file words'],
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );

    test('nothing is taken for lost', () async {
      expect(await store.takeLost('u1'), isEmpty);
      expect(await store.load('u1'), hasLength(3));
      debugDefaultTargetPlatformOverride = null;
    });

    test('signing out deletes the files at the new place', () async {
      final outside = kept('${h.dir.path}/elsewhere/o.bin');
      await store.save('u1', [
        ...await store.load('u1'),
        QueuedRecord(
          id: 'o1',
          conversationId: 'c1',
          createdAt: DateTime(2026, 10, 12, 9, 0, 4),
          file: PickedFile(
            id: 'o1',
            path: outside,
            name: 'o.bin',
            mime: 'application/octet-stream',
            size: 1,
          ),
        ),
      ]);
      expect(await store.load('u1'), hasLength(4), reason: 'fixture');

      await store.clear();
      for (final p in pathsNow()) {
        expect(File(p).existsSync(), isFalse, reason: p);
      }
      expect(
        File(outside).existsSync(),
        isTrue,
        reason: 'a file outside the app is not ours to delete',
      );
      expect(await store.load('u1'), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('Android: the folder stays', () {
    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await saveThree();
    });

    test(
      'all three load with their paths and captions, nothing lost',
      () async {
        expect(await store.takeLost('u1'), isEmpty);
        final back = await store.load('u1');
        expect([for (final r in back) r.id], ['p1', 'v1', 'f1']);
        expect(pathsOf(back), pathsNow());
        expect(
          [for (final r in back) r.body],
          ['photo words', 'video words', 'file words'],
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );

    test('signing out deletes the files', () async {
      final outside = kept('${h.dir.path}/elsewhere/o.bin');
      await store.save('u1', [
        ...await store.load('u1'),
        QueuedRecord(
          id: 'o1',
          conversationId: 'c1',
          createdAt: DateTime(2026, 10, 12, 9, 0, 4),
          file: PickedFile(
            id: 'o1',
            path: outside,
            name: 'o.bin',
            mime: 'application/octet-stream',
            size: 1,
          ),
        ),
      ]);
      expect(await store.load('u1'), hasLength(4), reason: 'fixture');

      await store.clear();
      for (final p in pathsNow()) {
        expect(File(p).existsSync(), isFalse, reason: p);
      }
      expect(
        File(outside).existsSync(),
        isTrue,
        reason: 'a file outside the app is not ours to delete',
      );
      expect(await store.load('u1'), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

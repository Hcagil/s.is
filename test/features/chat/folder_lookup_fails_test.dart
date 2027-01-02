// test/features/chat/folder_lookup_fails_test.dart
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

import 'data/store/store_harness.dart';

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

  /// One waiting photo record.
  Future<void> savePhoto() => store.save('u1', [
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
  ]);

  /// The update: the same content, under a new absolute path.
  void updateApp() {
    app = app.renameSync('${h.dir.path}/Application/BBBB');
    folders();
  }

  test(
    'control: after the app folder moved the waiting photo is still there',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await savePhoto();
      updateApp();
      await store.takeLost('u1');
      expect((await store.load('u1')).map((r) => r.id).toList(), ['p1']);
      debugDefaultTargetPlatformOverride = null;
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a failed folder lookup never deletes a waiting photo', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await savePhoto();
    updateApp();

    // Make folder lookup fail
    messenger.setMockMethodCallHandler(_channel, (call) async {
      throw PlatformException(code: 'no-folder');
    });

    // Attempt to load and take lost; should not delete the photo
    try {
      await store.load('u1');
    } catch (_) {}
    try {
      await store.takeLost('u1');
    } catch (_) {}

    // Restore normal folder lookup
    folders();

    // The waiting photo should still be present
    final ids = (await store.load('u1')).map((r) => r.id).toList();
    expect(ids, [
      'p1',
    ], reason: 'the waiting photo was deleted by a failed folder lookup');

    debugDefaultTargetPlatformOverride = null;
  }, timeout: const Timeout(Duration(minutes: 2)));
}

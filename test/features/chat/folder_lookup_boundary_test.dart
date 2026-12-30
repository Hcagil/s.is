// test/features/chat/folder_lookup_boundary_test.dart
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

  test('lookup fails, file and folder gone: load and takeLost throw, the row is kept', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await savePhoto();
    updateApp();

    // Delete the whole kept directory at the new support path
    Directory('${support()}/kept').deleteSync(recursive: true);

    // Make folder lookup fail
    messenger.setMockMethodCallHandler(_channel, (call) async {
      throw PlatformException(code: 'no-folder');
    });

    await expectLater(store.load('u1'), throwsA(anything));
    await expectLater(store.takeLost('u1'), throwsA(anything));

    folders();

    // Put the file back
    kept('${support()}/kept/p1/p.png');

    // The row should still exist
    expect((await store.load('u1')).map((r) => r.id).toList(), [
      'p1',
    ], reason: 'the row was deleted');

    debugDefaultTargetPlatformOverride = null;
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'lookup fails, file gone but its folder is there: the row is left out',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await savePhoto();

      // Delete only the file
      File('${support()}/kept/p1/p.png').deleteSync();

      // Make folder lookup fail
      messenger.setMockMethodCallHandler(_channel, (call) async {
        throw PlatformException(code: 'no-folder');
      });

      expect(await store.load('u1'), isEmpty);

      debugDefaultTargetPlatformOverride = null;
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

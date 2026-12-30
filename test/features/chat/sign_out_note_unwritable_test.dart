// test/features/chat/sign_out_note_unwritable_test.dart
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../../support/fakes.dart';
import '../../support/file_fakes.dart';
import '../../support/video_fakes.dart';

import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';

import 'data/store/store_harness.dart';

const _channel = MethodChannel('plugins.flutter.io/path_provider');

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Ann'));
  void set(SessionState s) => state = AsyncData(s);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late StoreHarness h;
  late DriftMessageStore db;
  late DriftSendQueueStore store;
  late Directory app;
  late String key;

  String tempPath() => '${app.path}/tmp';
  String supportPath() => '${app.path}/Library/Application Support';

  void folders() => messenger.setMockMethodCallHandler(_channel, (call) async {
    return switch (call.method) {
      'getTemporaryDirectory' => tempPath(),
      'getApplicationSupportDirectory' => supportPath(),
      'getApplicationDocumentsDirectory' => '${app.path}/Documents',
      _ => null,
    };
  });

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    db = h.open(owner: 'u1', key: key);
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

  Future<void> savePhoto() => store.save('u1', [
    QueuedRecord(
      id: 'p1',
      conversationId: 'c1',
      createdAt: DateTime(2026, 10, 12, 9, 0, 1),
      body: 'photo words',
      photo: QueuedPhoto(
        file: PickedFile(
          id: 'p1',
          path: kept('${supportPath()}/kept/p1/p.png'),
          name: 'p.png',
          mime: 'image/png',
          size: 1,
        ),
      ),
    ),
  ]);

  File note() => File('${h.dir.path}/queue_erase.json');
  var lookups = 0;
  void failLookups() =>
      messenger.setMockMethodCallHandler(_channel, (call) async {
        lookups++;
        throw PlatformException(code: 'no-folder');
      });
  void blockNote() => Directory(note().path).createSync();

  test(
    'control: lookup fails, note can be written: line empty, note there',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await savePhoto();
      expect(await store.load('u1'), isNotEmpty);
      failLookups();
      Object? error;
      try {
        await store.clear();
      } catch (e) {
        error = e;
      }
      folders();
      expect(lookups, greaterThan(0));
      expect(note().existsSync(), isTrue);
      expect(error, isNull, reason: 'clear threw: $error');
      expect(await store.load('u1'), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'lookup fails and the note cannot be written: the line is still emptied',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await savePhoto();
      expect(await store.load('u1'), isNotEmpty);
      blockNote();
      failLookups();
      Object? error;
      try {
        await store.clear();
      } catch (e) {
        error = e;
      }
      folders();
      expect(lookups, greaterThan(0));
      Directory(note().path).deleteSync(recursive: true);
      expect(
        await store.load('u1'),
        isEmpty,
        reason: 'the waiting line survived sign-out (clear threw: $error)',
      );
      expect(error, isNull, reason: 'clear threw because of the note: $error');
      debugDefaultTargetPlatformOverride = null;
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('real sign-out with an unwritable note: nothing of the line for the next member', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await savePhoto();
    expect(await store.load('u1'), isNotEmpty);
    final c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: store),
        messageStoreProvider.overrideWithValue(db),
        chatRepositoryProvider.overrideWithValue(ChatFake(self: 'u1')),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: supportPath()),
        ),
        sessionControllerProvider.overrideWith(_Session.new),
      ],
    );
    addTearDown(c.dispose);
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(chatListSnapshotOwnerProvider, (_, _) {});
    blockNote();
    failLookups();
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    await Future<void>.delayed(const Duration(seconds: 2));
    lookups = 0;
    (c.read(sessionControllerProvider.notifier) as _Session).set(
      const SignedOut(),
    );
    await Future<void>.delayed(const Duration(seconds: 5));
    folders();
    Directory(note().path).deleteSync(recursive: true);
    expect(
      h.deleteKeyCalls,
      greaterThan(0),
      reason: 'fixture: the store was not erased',
    );
    final db2 = h.open(owner: 'u2', key: await h.newKey());
    addTearDown(db2.close);
    final next = DriftSendQueueStore(db2);
    expect(
      await next.load('u1'),
      isEmpty,
      reason: 'u1 waiting rows are there for the next member',
    );
    expect(await next.load('u2'), isEmpty);
    debugDefaultTargetPlatformOverride = null;
  }, timeout: const Timeout(Duration(minutes: 2)));
}

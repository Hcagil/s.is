// test/features/chat/sign_out_folder_lookup_fails_test.dart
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
      const Allowed(Member(userId: 'u2', displayName: 'Bora'));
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

  Future<void> nextStart() async {
    final db2 = h.open(owner: 'u2', key: key);
    addTearDown(db2.close);
    final c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: DriftSendQueueStore(db2)),
        messageStoreProvider.overrideWithValue(db2),
        chatRepositoryProvider.overrideWithValue(ChatFake(self: 'u2')),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: supportPath()),
        ),
        sessionControllerProvider.overrideWith(_Session.new),
      ],
    );
    addTearDown(c.dispose);
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    await Future<void>.delayed(const Duration(seconds: 5));
  }

  test('control: sign-out removes the waiting photo file', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await savePhoto();
    await store.clear();
    final path = '${supportPath()}/kept/p1/p.png';
    expect(File(path).existsSync(), isFalse);
    debugDefaultTargetPlatformOverride = null;
  });

  test('folder lookup fails once at sign-out: the photo file is gone at the next start', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await savePhoto();
    var failed = false;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (!failed) {
        failed = true;
        throw PlatformException(code: 'no-folder');
      }
      return call.method == 'getTemporaryDirectory'
          ? tempPath()
          : supportPath();
    });
    try {
      await store.clear();
    } catch (_) {}
    expect(failed, isTrue, reason: 'fixture: lookup not asked');
    folders();
    await nextStart();
    final path = '${supportPath()}/kept/p1/p.png';
    expect(
      File(path).existsSync(),
      isFalse,
      reason: 'the photo of the signed-out member is still on the phone',
    );
    debugDefaultTargetPlatformOverride = null;
  });
}

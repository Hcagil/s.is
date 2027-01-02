@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

import 'data/store/store_harness.dart';
import '../../support/chat_delete_fakes.dart';
import '../../support/fakes.dart';
import '../../support/file_fakes.dart';
import '../../support/video_fakes.dart';

const _channel = MethodChannel('plugins.flutter.io/path_provider');

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
}

class _Net extends ChatFake {
  _Net() : super(self: 'u1');
  bool online = false;
  int tries = 0;
  final texts = <String>[];
  final photos = <String>[];

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    tries++;
    if (!online) {
      return const Err(NetworkFailure('No connection', retryable: true));
    }
    texts.add(id);
    return Ok(
      Message(
        id: id,
        conversationId: conversationId,
        senderId: 'u1',
        body: body,
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<Result<Message>> sendImage({
    required String conversationId,
    required PickedImage image,
    String body = '',
    String? replyTo,
  }) async {
    tries++;
    if (!online) {
      return const Err(NetworkFailure('No connection', retryable: true));
    }
    photos.add(image.id!);
    return Ok(
      Message(
        id: image.id!,
        conversationId: conversationId,
        senderId: 'u1',
        body: body,
        createdAt: DateTime.now(),
        attachmentPath: '$conversationId/${image.id}.png',
      ),
    );
  }
}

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

  test('a text and a photo waiting offline are still sent once after their chat is deleted', () async {
    // Save two records
    await store.save('u1', [
      QueuedRecord(
        id: 't1',
        conversationId: 'c1',
        createdAt: DateTime(2026, 10, 12, 9, 0, 0),
        body: 'waiting words',
      ),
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

    final path = '${support()}/kept/p1/p.png';
    final chat = _Net();
    const conv = Conversation(
      id: 'c1',
      other: Member(userId: 'u2', displayName: 'Bob'),
    );
    chat.conversationsResult = const Ok([conv]);
    final del = ChatDeleteFake(chat: chat);

    final c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: store),
        messageStoreProvider.overrideWithValue(db),
        chatRepositoryProvider.overrideWithValue(chat),
        chatDeleteRepositoryProvider.overrideWithValue(del),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: support()),
        ),
        sessionControllerProvider.overrideWith(_Session.new),
      ],
    );
    addTearDown(c.dispose);

    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(conversationListProvider, (_, _) {});
    c.listen(chatDeleteProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);

    Future<void> until(bool Function() done, String what) async {
      final start = DateTime.now();
      while (!done()) {
        if (DateTime.now().difference(start) > const Duration(seconds: 40)) {
          fail('timeout waiting for $what');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    await until(() => chat.tries > 0, 'offline try');
    c.read(chatDeleteProvider.notifier).start([conv]);
    await until(() => del.calls.contains('hide:c1'), 'server delete');
    await Future<void>.delayed(const Duration(seconds: 2));

    expect(
      File(path).existsSync(),
      isTrue,
      reason: 'the waiting photo file was removed before it was sent',
    );

    chat.online = true;
    await until(
      () => chat.texts.isNotEmpty && chat.photos.isNotEmpty,
      'both sent',
    );
    await Future<void>.delayed(const Duration(seconds: 7));

    expect(chat.texts, ['t1'], reason: 'text not sent exactly once');
    expect(chat.photos, ['p1'], reason: 'photo not sent exactly once');
  }, timeout: const Timeout(Duration(minutes: 3)));
}

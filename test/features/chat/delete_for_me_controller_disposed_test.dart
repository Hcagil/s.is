import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'data/store/store_harness.dart';

import '../../support/fakes.dart';
import '../../support/drift_stores.dart';
import '../../support/video_fakes.dart';

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'u1', displayName: 'Maya'));
}

Message _m(String id, String body) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'u2',
  body: body,
  createdAt: DateTime(2020),
  attachmentPath: 'c1/$id.png',
);

Future<void> run({required bool close}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final dir = await Directory.systemTemp.createTemp('att-');
  addTearDown(() => dir.delete(recursive: true));
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  final cache = FileAttachmentCache(root: () async => dir);
  final chat = ChatFake()
    ..history['c1'] = [_m('m1', 'quartzsecret'), _m('keep', 'otherwords')];
  final c = ProviderContainer(
    overrides: [
      ...videoOverrides(),
      chatRepositoryProvider.overrideWithValue(chat),
      presenceRepositoryProvider.overrideWithValue(PresenceFake()),
      sessionControllerProvider.overrideWith(_SignedIn.new),
      pushSourceProvider.overrideWithValue(PushSourceFake()),
      ...driftStoreOverrides(h.dir, key),
      attachmentCacheProvider.overrideWithValue(cache),
      deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    ],
  );
  addTearDown(() => quit(c));
  c.listen(currentUserIdProvider, (_, _) {});
  c.listen(conversationListProvider, (_, _) {});
  c.listen(chatDeleteProvider, (_, _) {});
  await c.read(sessionControllerProvider.future);
  c.listen(openConversationProvider, (_, _) {});
  final sub = c.listen(messagesProvider, (_, _) {});
  c.read(openConversationProvider.notifier).open('c1');
  await c.read(messagesProvider.future);
  chat.confirmSubscription();
  await Future<void>.delayed(const Duration(milliseconds: 30));
  final store = c.read(messageStoreProvider) as DriftMessageStore;
  for (
    var i = 0;
    i < 300 && !(await store.messageIds('c1')).contains('m1');
    i++
  ) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(await store.messageIds('c1'), contains('m1'));
  await cache.write('c1/m1.png', Uint8List.fromList([1]));
  await cache.write('c1/keep.png', Uint8List.fromList([1]));
  chat
    ..hideForMeResult = const Ok(null)
    ..holdWrite();
  final pending = c
      .read(messagesProvider.notifier)
      .hideForMe(_m('m1', 'quartzsecret'));
  await Future<void>.delayed(const Duration(milliseconds: 30));
  if (close) {
    sub.close();
    c.read(openConversationProvider.notifier).close();
    await c.pump();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      await c.read(messagesProvider.future),
      isEmpty,
      reason: 'the controller did not build again',
    );
  }
  chat.releaseWrite();
  await pending;
  await Future<void>.delayed(const Duration(seconds: 1));
  expect(await store.messageIds('c1'), isNot(contains('m1')), reason: 'row');
  expect(
    [for (final m in await store.newest('c1', limit: 50)) m.body],
    isNot(contains('quartzsecret')),
    reason: 'text',
  );
  expect(await cache.read('c1/m1.png'), isNull, reason: 'file');
  expect(await store.messageIds('c1'), contains('keep'));
  expect(await cache.read('c1/keep.png'), isNotNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'control: delete for me with the chat open: row, text and file are gone',
    () => run(close: false),
  );
  test(
    'delete for me, controller disposed before the yes: row, text and file are gone',
    () => run(close: true),
  );
}

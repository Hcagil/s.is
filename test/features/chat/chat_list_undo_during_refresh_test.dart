import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../../support/chat_delete_fakes.dart';
import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';
import 'chat_list_change_during_refresh_test.dart' show frames, ArchiveServer;

ChatFake three() => ChatFake()
  ..conversationsResult = Ok([
    conv('c1', bob, 1),
    conv('c2', cem, 2),
    conv('c3', bob, 3),
  ]);

void onceInPlace(WidgetTester t, String when) {
  expect(byKey('conversation-c1'), findsOneWidget, reason: when);
  expect(byKey('conversation-c2'), findsOneWidget, reason: when);
  expect(byKey('conversation-c3'), findsOneWidget, reason: when);
  expect(
    t.getTopLeft(byKey('conversation-c1')).dy,
    lessThan(t.getTopLeft(byKey('conversation-c2')).dy),
    reason: when,
  );
  expect(
    t.getTopLeft(byKey('conversation-c2')).dy,
    lessThan(t.getTopLeft(byKey('conversation-c3')).dy),
    reason: when,
  );
}

Future<void> tapKey(WidgetTester t, String key) async {
  await t.tap(byKey(key));
  await frames(t);
}

Future<void> menu(WidgetTester t, String item) async {
  await t.longPress(byKey('conversation-c2'));
  await frames(t);
  await tapKey(t, item);
}

Future<void> hide(WidgetTester t) async {
  await menu(t, 'chat-menu-delete');
  await tapKey(t, 'delete-chat-ok');
}

ProviderContainer scopeOf(WidgetTester t) => ProviderScope.containerOf(
  t.element(byKey('conversation-c1')),
  listen: false,
);

Future<(Future<void>,)> heldRead(WidgetTester t, ChatFake chat) async {
  chat.holdList();
  addTearDown(chat.releaseList);
  final done = scopeOf(t).read(conversationListProvider.notifier).refresh();
  await frames(t);
  return (done,);
}

Future<void> answer(WidgetTester t, ChatFake chat, Future<void> done) async {
  chat.releaseList();
  await frames(t);
  await done;
  await frames(t);
}

Future<void> undoTimeOver(WidgetTester t) async {
  for (var i = 0; i < 7; i++) {
    await t.pump(const Duration(seconds: 1));
  }
  await frames(t);
}

void main() {
  testWidgets(
    'hidden before the read, undone while it runs: there once, in its place',
    (t) async {
      final chat = three();
      await pumpCardList(
        t,
        chat: chat,
        del: ChatDeleteFake(chat: chat),
      );
      await hide(t);
      expect(byKey('conversation-c2'), findsNothing);
      final (done,) = await heldRead(t, chat);
      await tapKey(t, 'chat-undo-button');
      onceInPlace(t, 'before the answer');
      await answer(t, chat, done);
      onceInPlace(t, 'after the answer');
      await undoTimeOver(t);
      onceInPlace(t, 'after the undo time');
    },
  );

  testWidgets(
    'hidden and undone while the read runs: there once, in its place',
    (t) async {
      final chat = three();
      await pumpCardList(
        t,
        chat: chat,
        del: ChatDeleteFake(chat: chat),
      );
      final (done,) = await heldRead(t, chat);
      await hide(t);
      expect(byKey('conversation-c2'), findsNothing);
      await tapKey(t, 'chat-undo-button');
      onceInPlace(t, 'before the answer');
      await answer(t, chat, done);
      onceInPlace(t, 'after the answer');
      await undoTimeOver(t);
      onceInPlace(t, 'after the undo time');
    },
  );

  testWidgets(
    'archived, then unarchived while the read runs: the old answer does not take it away',
    (t) async {
      final chat = three();
      await pumpCardList(t, chat: chat, archive: ArchiveServer(chat));
      await menu(t, 'chat-menu-archive');
      expect(byKey('conversation-c2'), findsNothing);
      final (done,) = await heldRead(t, chat);
      final f = scopeOf(t)
          .read(conversationListProvider.notifier)
          .setArchived('c2', false);
      await frames(t);
      await f;
      await frames(t);
      onceInPlace(t, 'before the answer');
      await answer(t, chat, done);
      onceInPlace(t, 'after the answer');
    },
  );

  testWidgets(
    'unarchived and archived again while the read runs: it stays hidden',
    (t) async {
      final chat = three();
      await pumpCardList(t, chat: chat, archive: ArchiveServer(chat));
      final (done,) = await heldRead(t, chat);
      await menu(t, 'chat-menu-archive');
      expect(byKey('conversation-c2'), findsNothing);
      await answer(t, chat, done);
      expect(byKey('conversation-c2'), findsNothing);
      expect(byKey('conversation-c1'), findsOneWidget);
    },
  );
}

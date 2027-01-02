// test/features/chat/unsent_draft_gone_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));

class HidingChat extends NetChat implements HiddenChatRepository {
  HidingChat(super.net, this.kept);
  final Set<String> kept;
  @override
  Set<String> get hiddenChats => kept;
}

Future<T> pumped<T>(WidgetTester t, Future<T> f) async {
  int i = 0;
  while (i < 300) {
    await t.pump(const Duration(milliseconds: 100));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    i++;
  }
  return await f;
}

Future<String?> stored(WidgetTester t, String chat) async {
  final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
  return (await pumped(t, c.read(draftStoreProvider).load('u1', chat)))?.text;
}

Future<void> wait(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await t.pump(const Duration(seconds: 1));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

Future<void> save(WidgetTester t, String chat) async {
  await pumped(
    t,
    ProviderScope.containerOf(t.element(find.byType(SisApp)))
        .read(draftStoreProvider)
        .save('u1', chat, 'words', null),
  );
}

Future<NetChat> start(
  WidgetTester t,
  Net net, {
  List<Message>? history,
  DraftStore Function(DraftStore)? wrapDrafts,
  Set<String> hidden = const {},
  bool listed = true,
}) => startApp(
  t,
  net: net,
  dir: dir,
  key: key,
  rows: [
    if (listed)
      Conversation(
        id: 'c1',
        other: bob,
        lastMessage: 'old two',
        lastMessageAt: DateTime.now().toUtc().subtract(
          const Duration(minutes: 5),
        ),
        lastSenderId: 'ub',
      ),
    Conversation(id: 'c2', other: bob),
  ],
  history:
      history ??
      [
        Message(
          id: 'h1',
          conversationId: 'c1',
          senderId: 'ub',
          body: 'old one',
          createdAt: DateTime.now().toUtc().subtract(
            const Duration(minutes: 10),
          ),
        ),
        Message(
          id: 'h2',
          conversationId: 'c1',
          senderId: 'ub',
          body: 'old two',
          createdAt: DateTime.now().toUtc().subtract(
            const Duration(minutes: 5),
          ),
        ),
      ],
  wrapDrafts: wrapDrafts,
  chatOf: (n) => HidingChat(n, hidden),
);

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
  await hop(t);
}

Future<void> open(WidgetTester t) async {
  for (var i = 0; i < 50 && byKey('conversation-c1').evaluate().isEmpty; i++) {
    await hop(t);
  }
  await t.tap(byKey('conversation-c1'));
  await hop(t);
}

/// The text leaves by itself, some time after the list came.
Future<void> gone(WidgetTester t, String chat) {
  final store = ProviderScope.containerOf(t.element(find.byType(SisApp)))
      .read(draftStoreProvider);
  return until(
    t,
    'the removal of the text in $chat',
    () async => await store.load('u1', chat) == null,
  );
}

late Directory dir;
late String key;

void main() {
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('a hidden chat that can still be written in keeps its text', (
    WidgetTester t,
  ) async {
    await start(t, Net());
    await listStored(t);
    await save(t, 'c9');
    await close(t);
    await start(t, Net(), hidden: {'c9'});
    await wait(t, 5);
    expect(await stored(t, 'c9'), 'words');
  });

  testWidgets(
    'a chat gone for good (off the list, not hidden: left, removed, blocked) loses its text',
    (WidgetTester t) async {
      await start(t, Net());
      await listStored(t);
      await save(t, 'c9');
      await close(t);
      await start(t, Net());
      await gone(t, 'c9');
    },
  );

  testWidgets(
    'a list that fails drops nothing; when it comes late the gone chat loses its text and the hidden one keeps it',
    (WidgetTester t) async {
      await start(t, Net());
      await listStored(t);
      await save(t, 'c8');
      await save(t, 'c9');
      expect(await stored(t, 'c8'), 'words', reason: 'setup: saved');
      await close(t);
      final net = Net()
        ..up = false
        ..failAfter = const Duration(seconds: 1);
      await start(t, net, hidden: {'c9'});
      await wait(t, 5);
      expect(await stored(t, 'c8'), 'words');
      net.restore();
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      c.read(conversationListProvider.notifier).refresh();
      await gone(t, 'c8');
      expect(await stored(t, 'c9'), 'words');
    },
  );

  testWidgets('a deleted chat loses its text, also after a restart', (
    WidgetTester t,
  ) async {
    await start(t, Net());
    await listStored(t);
    await save(t, 'c1');
    await wait(t, 2);
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    final row = c
        .read(conversationListProvider)
        .value!
        .firstWhere((x) => x.id == 'c1');
    c.read(chatDeleteProvider.notifier).start([row]);
    await gone(t, 'c1');
    await close(t);
    await start(t, Net(), hidden: {'c1'}, listed: false);
    await wait(t, 5);
    expect(await stored(t, 'c1'), isNull);
  });
}

// test/features/chat/unsent_draft_kept_test.dart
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

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));

class Full implements DraftStore {
  Full(this.inner);
  final DraftStore inner;
  bool full = false;
  int saves = 0;
  @override
  Future<StoredDraft?> load(String userId, String conversationId) =>
      inner.load(userId, conversationId);
  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) async {
    saves++;
    if (full) throw Exception('database or disk is full');
    return inner.save(userId, conversationId, text, replyToId);
  }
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

late Directory dir;
late String key;

Future<NetChat> start(
  WidgetTester t,
  Net net, {
  List<Message>? history,
  DraftStore Function(DraftStore)? wrapDrafts,
}) => startApp(
  t,
  net: net,
  dir: dir,
  key: key,
  rows: [
    Conversation(
      id: 'c1',
      other: bob,
      lastMessage: 'old two',
      lastMessageAt: DateTime.now().toUtc().subtract(
        const Duration(minutes: 5),
      ),
      lastSenderId: 'ub',
    ),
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

void main() {
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'control: unsent text of a listed chat is there after a restart',
    (WidgetTester t) async {
      await start(t, Net());
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      await pumped(
        t,
        c.read(draftStoreProvider).save('u1', 'c1', 'words', null),
      );
      await close(t);
      await start(t, Net());
      await wait(t, 5);
      expect(await stored(t, 'c1'), 'words');
    },
  );

  testWidgets(
    'unsent text of a chat the server list leaves out (hidden chat opened again) is there after a restart',
    (WidgetTester t) async {
      await start(t, Net());
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      await pumped(
        t,
        c.read(draftStoreProvider).save('u1', 'c9', 'words', null),
      );
      await close(t);
      await start(t, Net());
      await wait(t, 5);
      expect(await stored(t, 'c9'), 'words');
    },
  );

  testWidgets('control: with space, typed text is saved', (
    WidgetTester t,
  ) async {
    await start(t, Net(), wrapDrafts: Full.new);
    await open(t);
    await t.enterText(byKey('composer-field'), 'typed');
    await wait(t, 3);
    expect(await stored(t, 'c1'), 'typed');
  });

  testWidgets(
    'a save that failed is tried again when the app goes to the background',
    (WidgetTester t) async {
      late Full f;
      await start(t, Net(), wrapDrafts: (s) => f = Full(s));
      await open(t);
      f.full = true;
      await t.enterText(byKey('composer-field'), 'typed');
      await wait(t, 45);
      f.full = false;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await wait(t, 3);
      expect(await stored(t, 'c1'), 'typed');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets(
    'a save that failed is tried again by itself after space returns',
    (WidgetTester t) async {
      late Full f;
      await start(t, Net(), wrapDrafts: (s) => f = Full(s));
      await open(t);
      f.full = true;
      await t.enterText(byKey('composer-field'), 'typed');
      await wait(t, 3);
      f.full = false;
      await wait(t, 120);
      expect(await stored(t, 'c1'), 'typed');
    },
  );

  testWidgets(
    'nothing touched: text is saved even when space returns after a long time',
    (WidgetTester t) async {
      late Full f;
      await start(t, Net(), wrapDrafts: (s) => f = Full(s));
      await open(t);
      f.full = true;
      await t.enterText(byKey('composer-field'), 'typed');
      await wait(t, 45);
      f.full = false;
      await wait(t, 600);
      expect(await stored(t, 'c1'), 'typed');
    },
  );

  testWidgets('a full phone is not hammered with tries', (
    WidgetTester t,
  ) async {
    late Full f;
    await start(t, Net(), wrapDrafts: (s) => f = Full(s));
    await open(t);
    f.full = true;
    await t.enterText(byKey('composer-field'), 'typed');
    await wait(t, 120);
    expect(f.saves, lessThan(30));
  });
}

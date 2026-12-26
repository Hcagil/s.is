// test/features/chat/unsent_draft_retry_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/application/session_controller.dart';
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

void back(WidgetTester t) {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    t.binding.handleAppLifecycleStateChanged(s);
  }
}

void front(WidgetTester t) {
  for (final s in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    t.binding.handleAppLifecycleStateChanged(s);
  }
}

Future<Full> fullPhone(WidgetTester t) async {
  late Full f;
  await start(t, Net(), wrapDrafts: (s) => f = Full(s));
  await open(t);
  f.full = true;
  await t.enterText(byKey('composer-field'), 'typed');
  await wait(t, 5);
  return f;
}

Future<void> end(WidgetTester t) async {
  front(t);
  await t.pump(const Duration(seconds: 1));
  await close(t);
}

void main() {
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('coming back to the front tries at once', (WidgetTester t) async {
    final f = await fullPhone(t);
    await wait(t, 200);
    back(t);
    await wait(t, 3);
    f.full = false;
    await wait(t, 100);
    expect(await stored(t, 'c1'), isNull);
    front(t);
    await wait(t, 2);
    expect(await stored(t, 'c1'), 'typed');
    await t.pump(const Duration(seconds: 1));
    await close(t);
  });

  testWidgets('going to the background tries at once', (WidgetTester t) async {
    final f = await fullPhone(t);
    await wait(t, 200);
    f.full = false;
    back(t);
    await wait(t, 2);
    expect(await stored(t, 'c1'), 'typed');
    await end(t);
  });

  testWidgets('no tries while in the background', (WidgetTester t) async {
    final f = await fullPhone(t);
    back(t);
    await wait(t, 3);
    final n = f.saves;
    await wait(t, 600);
    expect(f.saves, n);
    await end(t);
  });

  testWidgets('tries end once the text is saved', (WidgetTester t) async {
    final f = await fullPhone(t);
    f.full = false;
    await wait(t, 70);
    expect(await stored(t, 'c1'), 'typed');
    final n = f.saves;
    await wait(t, 300);
    expect(f.saves, n);
    await close(t);
  });

  testWidgets('tries end once the box is cleared', (WidgetTester t) async {
    final f = await fullPhone(t);
    await t.enterText(byKey('composer-field'), '');
    await wait(t, 3);
    f.full = false;
    await wait(t, 70);
    final n = f.saves;
    await wait(t, 300);
    expect(f.saves, n);
    expect(await stored(t, 'c1'), isNull);
    await close(t);
  });

  testWidgets('tries end once the text is sent', (WidgetTester t) async {
    final f = await fullPhone(t);
    await t.tap(byKey('composer-send'));
    await wait(t, 3);
    f.full = false;
    await wait(t, 70);
    final n = f.saves;
    await wait(t, 300);
    expect(f.saves, n);
    expect(await stored(t, 'c1'), isNull);
    await close(t);
  });

  testWidgets('tries end at sign-out', (WidgetTester t) async {
    final f = await fullPhone(t);
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    c.read(sessionControllerProvider.notifier).signOut();
    await wait(t, 10);
    final n = f.saves;
    await wait(t, 600);
    expect(f.saves, n);
    await close(t);
  });

  testWidgets('the pause between tries grows but never passes 60 seconds', (
    WidgetTester t,
  ) async {
    final f = await fullPhone(t);
    final gaps = <int>[];
    var last = f.saves;
    var quiet = 0;
    for (var i = 0; i < 600; i++) {
      await wait(t, 1);
      if (f.saves > last) {
        gaps.add(quiet);
        quiet = 0;
        last = f.saves;
      } else {
        quiet++;
      }
    }
    gaps.add(quiet);
    expect(gaps.reduce((a, b) => a > b ? a : b), inInclusiveRange(40, 60));
    await close(t);
  });
}

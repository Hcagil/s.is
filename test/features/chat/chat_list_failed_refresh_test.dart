import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/loading.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 40; i++) {
    await t.pump(const Duration(milliseconds: 25));
  }
}

Future<({Future<void> done})> heldRefresh(
  WidgetTester t,
  ChatFake chat,
  Result<List<Conversation>> answer,
) async {
  final container = ProviderScope.containerOf(
    t.element(byKey('conversation-c1')),
    listen: false,
  );
  final real = chat.conversationsResult;
  chat.conversationsResult = answer;
  final n = chat.calls.where((c) => c == 'conversations').length;
  chat.holdList();
  addTearDown(chat.releaseList);
  final done = container
      .read(conversationListProvider.notifier)
      .refresh()
      .catchError((_) {});
  await frames(t);
  expect(chat.calls.where((c) => c == 'conversations').length, greaterThan(n));
  chat.conversationsResult = real;
  return (done: done);
}

void main() {
  late ChatFake chat;

  setUp(() {
    chat = ChatFake(self: 'u1')
      ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
  });

  testWidgets('a live message before the refresh stays when its answer lands', (
    WidgetTester t,
  ) async {
    await pumpCardList(t, chat: chat);
    chat.deliver(
      Message(
        id: 'mx',
        conversationId: 'c2',
        senderId: cem.userId,
        body: 'fresh words',
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await frames(t);
    final h = await heldRefresh(t, chat, chat.conversationsResult);
    void check(String when) {
      expect(
        find.textContaining('fresh words', findRichText: true),
        findsOneWidget,
        reason: when,
      );
      expect(
        t.getTopLeft(byKey('conversation-c2')).dy,
        lessThan(t.getTopLeft(byKey('conversation-c1')).dy),
        reason: when,
      );
    }

    check('before');
    chat.releaseList();
    await frames(t);
    await h.done;
    await frames(t);
    check('after');
  });

  testWidgets(
    'a live message during a slow refresh stays when the older answer lands',
    (WidgetTester t) async {
      await pumpCardList(t, chat: chat);
      final h = await heldRefresh(t, chat, chat.conversationsResult);
      chat.deliver(
        Message(
          id: 'mx',
          conversationId: 'c2',
          senderId: cem.userId,
          body: 'fresh words',
          createdAt: DateTime.now().toUtc(),
        ),
      );
      await frames(t);
      void check(String when) {
        expect(
          find.textContaining('fresh words', findRichText: true),
          findsOneWidget,
          reason: when,
        );
        expect(
          t.getTopLeft(byKey('conversation-c2')).dy,
          lessThan(t.getTopLeft(byKey('conversation-c1')).dy),
          reason: when,
        );
      }

      check('before');
      chat.releaseList();
      await frames(t);
      await h.done;
      await frames(t);
      check('after');
    },
  );

  testWidgets('a failed refresh keeps the rows', (WidgetTester t) async {
    await pumpCardList(t, chat: chat);
    final h = await heldRefresh(
      t,
      chat,
      const Err(NetworkFailure('offline', retryable: true)),
    );
    expect(byKey('conversation-c1'), findsOneWidget);
    expect(byKey('conversation-c2'), findsOneWidget);
    chat.releaseList();
    await frames(t);
    await h.done;
    await frames(t);
    expect(byKey('conversation-c1'), findsOneWidget);
    expect(byKey('conversation-c2'), findsOneWidget);
  });

  testWidgets('a failed refresh keeps a message that arrived meanwhile', (
    WidgetTester t,
  ) async {
    await pumpCardList(t, chat: chat);
    final h = await heldRefresh(
      t,
      chat,
      const Err(NetworkFailure('offline', retryable: true)),
    );
    chat.deliver(
      Message(
        id: 'mx',
        conversationId: 'c2',
        senderId: cem.userId,
        body: 'fresh words',
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await frames(t);
    expect(
      find.textContaining('fresh words', findRichText: true),
      findsOneWidget,
    );
    chat.releaseList();
    await frames(t);
    await h.done;
    await frames(t);
    expect(
      find.textContaining('fresh words', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('a failed refresh keeps a pin made meanwhile', (
    WidgetTester t,
  ) async {
    await pumpCardList(t, chat: chat);
    final h = await heldRefresh(
      t,
      chat,
      const Err(NetworkFailure('offline', retryable: true)),
    );
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-pin'));
    await frames(t);
    chat.releaseList();
    await frames(t);
    await h.done;
    await frames(t);
    expect(
      t.getTopLeft(byKey('conversation-c2')).dy,
      lessThan(t.getTopLeft(byKey('conversation-c1')).dy),
    );
  });

  testWidgets('a failed refresh keeps an archive made meanwhile', (
    WidgetTester t,
  ) async {
    await pumpCardList(t, chat: chat);
    final h = await heldRefresh(
      t,
      chat,
      const Err(NetworkFailure('offline', retryable: true)),
    );
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-archive'));
    await frames(t);
    chat.releaseList();
    await frames(t);
    await h.done;
    await frames(t);
    expect(byKey('conversation-c2'), findsNothing);
  });

  testWidgets('a failed refresh keeps a delete made meanwhile', (
    WidgetTester t,
  ) async {
    await pumpCardList(t, chat: chat);
    final h = await heldRefresh(
      t,
      chat,
      const Err(NetworkFailure('offline', retryable: true)),
    );
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-delete'));
    await frames(t);
    await t.tap(byKey('delete-chat-ok'));
    await frames(t);
    for (var i = 0; i < 7; i++) {
      await t.pump(const Duration(seconds: 1));
      await frames(t);
    }
    chat.releaseList();
    await frames(t);
    await h.done;
    await frames(t);
    expect(byKey('conversation-c2'), findsNothing);
  });

  testWidgets(
    'a refused refresh shows the error, and Retry shows loading, not the old rows',
    (WidgetTester t) async {
      await pumpCardList(t, chat: chat);
      final h = await heldRefresh(t, chat, const Err(DeniedFailure()));
      chat.releaseList();
      await frames(t);
      await h.done;
      await frames(t);
      final retry = find.textContaining(
        RegExp('retry|try again', caseSensitive: false),
      );
      expect(retry, findsOneWidget);
      expect(byKey('conversation-c1'), findsNothing);
      chat.holdList();
      addTearDown(chat.releaseList);
      await t.tap(retry);
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(
          byKey('conversation-c1'),
          findsNothing,
          reason: 'old row, frame $i',
        );
      }
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byType(SisLoadingLogo), findsWidgets);
      chat.releaseList();
      await frames(t);
      expect(byKey('conversation-c1'), findsOneWidget);
    },
  );
}

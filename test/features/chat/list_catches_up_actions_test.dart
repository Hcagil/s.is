import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 40; i++) {
    await t.pump(const Duration(milliseconds: 25));
  }
}

int reads(ChatFake chat) =>
    chat.calls.where((c) => c == 'conversations').length;

/// The server's rows: c1 got new words; c2 as given.
Result<List<Conversation>> rows({
  bool pinned = false,
  bool archived = false,
  bool marked = false,
}) => Ok([
  Conversation(
    id: 'c1',
    other: bob,
    lastMessage: 'server words',
    lastMessageAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
    lastSenderId: bob.userId,
  ),
  conv('c2', cem, 2, pinned: pinned, archived: archived, marked: marked),
]);

/// Leaves a failed list read behind, then holds the retry's read in flight.
Future<void> retryInFlight(WidgetTester t, ChatFake chat) async {
  await pumpCardList(t, chat: chat);
  chat.conversationsResult = const Err(
    NetworkFailure('offline', retryable: true),
  );
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    t.binding.handleAppLifecycleStateChanged(s);
  }
  await frames(t);
  chat.conversationsResult = rows();
  chat.holdList();
  addTearDown(chat.releaseList);
  final before = reads(chat);
  for (var i = 0; i < 20 && reads(chat) == before; i++) {
    await frames(t);
  }
  expect(reads(chat), before + 1, reason: 'a retry is on its way');
  expect(find.textContaining('server words', findRichText: true), findsNothing);
}

/// The held, older answer arrives.
Future<void> answerArrives(WidgetTester t, ChatFake chat) async {
  chat.releaseList();
  await frames(t);
  await frames(t);
  expect(
    find.textContaining('server words', findRichText: true),
    findsOneWidget,
    reason: 'the answer was used',
  );
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 10));
}

void main() {
  testWidgets('a pin made while the retry is on its way stays', (
    WidgetTester t,
  ) async {
    final chat = ChatFake(self: 'u1')
      ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
    await retryInFlight(t, chat);
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-pin'));
    await frames(t);
    chat.conversationsResult = rows(pinned: true);
    await answerArrives(t, chat);
    expect(
      t.getTopLeft(byKey('conversation-c2')).dy,
      lessThan(t.getTopLeft(byKey('conversation-c1')).dy),
    );
    await close(t);
  });

  testWidgets('an archive made while the retry is on its way stays', (
    WidgetTester t,
  ) async {
    final chat = ChatFake(self: 'u1')
      ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
    await retryInFlight(t, chat);
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-archive'));
    await frames(t);
    chat.conversationsResult = rows(archived: true);
    await answerArrives(t, chat);
    expect(byKey('conversation-c2'), findsNothing);
    await close(t);
  });

  testWidgets('mark unread made while the retry is on its way stays', (
    WidgetTester t,
  ) async {
    final chat = ChatFake(self: 'u1')
      ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
    await retryInFlight(t, chat);
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-unread'));
    await frames(t);
    chat.conversationsResult = rows(marked: true);
    await answerArrives(t, chat);
    final container = ProviderScope.containerOf(
      t.element(byKey('conversation-c1')),
      listen: false,
    );
    final list = container.read(conversationListProvider).value!;
    expect(list.firstWhere((c) => c.id == 'c2').markedUnread, isTrue);
    await close(t);
  });

  testWidgets('a delete made while the retry is on its way stays', (
    WidgetTester t,
  ) async {
    final chat = ChatFake(self: 'u1')
      ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
    await retryInFlight(t, chat);
    await openCard(t, 'c2');
    await t.tap(byKey('chat-menu-delete'));
    await frames(t);
    await t.tap(byKey('delete-chat-ok'));
    await frames(t);
    await answerArrives(t, chat);
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(seconds: 1));
      await frames(t);
    }
    expect(byKey('conversation-c2'), findsNothing);
    await close(t);
  });
}

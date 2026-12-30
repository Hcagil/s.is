import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show messageStoreProvider;
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/fakes.dart' show PushSourceFake;
import '../../support/offline_app.dart' show hop, startApp, listStored, until;
import '../../support/offline_net.dart' show Net;
import 'read_above_rig.dart';
import 'read_marks_tap_test.dart' show TwoChat, two, chatB, tapB, forB;

class ColdChat extends TwoChat {
  ColdChat(super.net, super.server, {required this.brandNew}) {
    if (brandNew) {
      history[chatB] = [];
      c2Read = 0;
    }
  }
  final bool brandNew;

  /// The list's answer is the server as it stood when it was asked.
  bool oldAnswer = false;
  int listAsks = 0;
  int listAnswers = 0;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final before = [...history[chatB]!];
    listAsks++;
    Result<List<Conversation>> r;
    try {
      r = await super.conversations();
    } on StateError {
      // B has no message yet, so the server's list does not hold it.
      r = conversationsResult;
    }
    listAnswers++;
    if (r is! Ok<List<Conversation>>) return r;
    if (!oldAnswer) return r;
    return Ok([
      for (final c in r.value)
        if (c.id != chatB)
          c
        else if (before.isNotEmpty)
          Conversation(
            id: chatB,
            other: c.other,
            lastMessage: before.last.body,
            lastMessageAt: before.last.createdAt,
            lastSenderId: before.last.senderId,
            unread: 0,
          ),
    ]);
  }
}

Future<void> step(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 20));
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
}

Finder shown() => find.descendant(
  of: find.byType(MessageScreen),
  matching: find.text('for b'),
);

Future<List<String>> stored(WidgetTester t) async {
  final store = app(t).read(messageStoreProvider) as DriftMessageStore;
  var ids = <String>[];
  await until(t, 'a store read', () async {
    ids = [for (final m in await store.newest(chatB, limit: 50)) m.id];
    return true;
  });
  return ids;
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  for (final case_ in [
    ('the list answer holds B', false, false),
    ('the list answer is older than the message', false, true),
    ('brand new chat, the list answer is older than it', true, true),
  ]) {
    final (name, brandNew, oldAnswer) = case_;
    testWidgets(
      'cold start by a tap on B, $name: the message stays and is read before the list answers (a second mark is fine: a mark only moves the read time forward)',
      (t) async {
        final history = Completer<void>();
        await startApp(
          t,
          net: Net(),
          dir: dir,
          key: key,
          rows: const [],
          history: const [],
          push: PushSourceFake(launchConversationId: chatB),
          chatOf: (net) {
            final c = ColdChat(net, server, brandNew: brandNew)
              ..oldAnswer = oldAnswer
              ..holdB = history
              ..holdList();
            chat = two = c;
            return c;
          },
        );
        t.view.physicalSize = const Size(800, 1200);
        final cold = two as ColdChat;
        chat.confirmAllSubscription();
        for (var i = 0; i < 250 && two.readsOfB == 0; i++) {
          await step(t);
        }
        // fixture guards
        expect(two.readsOfB, 1);
        expect(find.byType(MessageScreen), findsOneWidget);
        expect(loaded(t), isEmpty);
        expect(cold.listAsks, greaterThan(0));
        expect(cold.listAnswers, 0);
        expect(chat.hasLiveListener(chatB), isTrue);
        two.ids.clear();
        forB();
        expect(two.unreadB, 1);
        for (var i = 0; i < 3; i++) {
          await step(t);
        }
        history.complete();
        for (var i = 0; i < 250 && shown().evaluate().isEmpty; i++) {
          await step(t);
        }
        expect(shown(), findsOneWidget);
        expect(cold.listAnswers, 0, reason: 'fixture: the list is still out');
        expect(two.ids, [
          chatB,
        ], reason: 'the mark leaves before the late list answer');
        chat.releaseList();
        for (var i = 0; i < 4; i++) {
          await hop(t);
        }
        await t.pump(const Duration(milliseconds: 500));
        expect(cold.listAnswers, greaterThan(0));
        expect(
          shown(),
          findsOneWidget,
          reason: 'the message stays on the screen',
        );
        expect(
          await stored(t),
          contains('c2-away'),
          reason: 'and in the store',
        );
        expect(two.unreadB, 0);
        expect(
          two.ids.length,
          inInclusiveRange(1, 2),
          reason: 'marks: ${two.ids}',
        );
        expect(two.ids, everyElement(chatB));
        await endApp(t);
      },
    );
  }

  testWidgets(
    'brand new chat, the list answer came just before its first message: the tap does not wipe it',
    (t) async {
      await startApp(
        t,
        net: Net(),
        dir: dir,
        key: key,
        rows: const [],
        history: const [],
        chatOf: (net) => chat = two = ColdChat(net, server, brandNew: true),
      );
      t.view.physicalSize = const Size(800, 1200);
      await listStored(t);
      chat.confirmAllSubscription();
      await hop(t);
      expect(
        byKey('conversation-$chatB'),
        findsNothing,
        reason: 'fixture: B is not on the list',
      );
      two.ids.clear();
      forB();
      tapB(t);
      for (var i = 0; i < 250 && shown().evaluate().isEmpty; i++) {
        await step(t);
      }
      chat.confirmSubscription();
      for (var i = 0; i < 4; i++) {
        await hop(t);
      }
      await t.pump(const Duration(milliseconds: 500));
      expect(
        shown(),
        findsOneWidget,
        reason: 'the message stays on the screen',
      );
      expect(await stored(t), contains('c2-away'), reason: 'and in the store');
      expect(two.unreadB, 0);
      expect(two.ids, [chatB], reason: 'exactly one read mark');
      await endApp(t);
    },
  );
}

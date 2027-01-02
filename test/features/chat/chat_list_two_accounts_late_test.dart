import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/chat_card_pump.dart';
import '../../support/chat_delete_fakes.dart';
import '../../support/pin_fakes.dart';
import 'chat_list_failed_refresh_test.dart' show frames;
import 'chat_list_two_accounts_test.dart'
    show SlowChat, above, appOf, boras, refuse, signsIn;

Finder words(String s) => find.textContaining(s, findRichText: true);

Message toC2(String id, String body) => Message(
  id: id,
  conversationId: 'c2',
  senderId: cem.userId,
  body: body,
  createdAt: DateTime.now().toUtc(),
);

SlowChat mayas() {
  final chat = SlowChat()
    ..conversationsResult = Ok<List<Conversation>>([
      conv('c1', bob, 1),
      conv('c2', cem, 2, unread: 2),
    ]);
  addTearDown(chat.answerAll);
  return chat;
}

void main() {
  for (final refused in [true, false]) {
    testWidgets(
      'a chat opened by the old account, answered late (${refused ? 'refused' : 'ok'}), leaves the unread count of the new one',
      (t) async {
        final chat = mayas();
        chat.markReadResult = refused ? refuse : const Ok<void>(null);
        chat.holdMarkRead();
        addTearDown(chat.releaseMarkRead);

        await pumpCardList(t, chat: chat);
        final c = appOf(t);

        await t.tap(byKey('conversation-c2'));
        await frames(t);
        expect(chat.calls, contains('markRead:c2'));

        await t.pageBack();
        await frames(t);

        await signsIn(t, c, chat, [
          boras('c1', bob, 1),
          boras('c2', cem, 2, unread: 3),
        ]);

        void check(String when) => expect(
          find.descendant(of: byKey('unread-c2'), matching: find.text('3')),
          findsOneWidget,
          reason: when,
        );

        check('before');
        chat.releaseMarkRead();
        await frames(t);
        check('after');
      },
    );
  }

  testWidgets('a list answer of the old account that comes late is dropped', (
    t,
  ) async {
    final chat = mayas();
    await pumpCardList(t, chat: chat);
    final c = appOf(t);
    chat.holding = true;
    final done = c
        .read(conversationListProvider.notifier)
        .refresh()
        .catchError((_) {});
    await frames(t);
    expect(chat.reads, hasLength(1));

    await signsIn(t, c, chat, [boras('c1', bob, 1)]);
    chat.answerAll();
    await frames(t);
    await done;
    await frames(t);

    expect(byKey('conversation-c2'), findsNothing);
    expect(words('bora c1'), findsOneWidget);
    expect(words('hi c1'), findsNothing);
  });

  testWidgets(
    'a live message on the stream of the old account changes nothing for the new one',
    (t) async {
      final chat = mayas();
      await pumpCardList(t, chat: chat);
      expect(chat.joins, isNotEmpty);
      final old = [...chat.joins];

      await signsIn(t, appOf(t), chat, [
        boras('c1', bob, 1),
        boras('c2', cem, 2),
      ]);

      expect(chat.joins.length, greaterThan(old.length));
      for (final live in old) {
        live.add(toC2('m1', 'for maya'));
      }
      await frames(t);
      expect(words('for maya'), findsNothing);
      expect(above(t, 'c1', 'c2'), isTrue);

      chat.joins.last.add(toC2('m2', 'for bora'));
      await frames(t);
      expect(
        words('for bora'),
        findsOneWidget,
        reason: 'control: her own stream is heard',
      );
    },
  );

  testWidgets(
    'a delete of the old account still in its undo time hides nothing for the new one',
    (t) async {
      final chat = mayas();
      final del = ChatDeleteFake(chat: chat);
      await pumpCardList(t, chat: chat, del: del);
      await openCard(t, 'c2');
      await t.tap(byKey('chat-menu-delete'));
      await frames(t);
      await t.tap(byKey('delete-chat-ok'));
      await t.pump(const Duration(milliseconds: 300));
      expect(del.calls, isEmpty, reason: 'undo time still runs');

      await signsIn(t, appOf(t), chat, [
        boras('c1', bob, 1),
        boras('c2', cem, 2),
      ]);

      final sent = [...del.calls];
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      await frames(t);
      expect(del.calls, sent, reason: 'nothing hidden under the new account');
      expect(byKey('conversation-c2'), findsOneWidget);
    },
  );

  for (final refused in [true, false]) {
    testWidgets(
      'a delete the server answers late (${refused ? 'refused' : 'ok'}) hides nothing for the new account',
      (t) async {
        final chat = mayas();
        final gate = Completer<void>();
        final del = ChatDeleteFake()
          ..hold = gate
          ..hideResult = refused ? refuse : const Ok<void>(null);
        await pumpCardList(t, chat: chat, del: del);
        final c = appOf(t);
        await openCard(t, 'c2');
        await t.tap(byKey('chat-menu-delete'));
        await frames(t);
        await t.tap(byKey('delete-chat-ok'));
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        await frames(t);
        expect(del.calls, ['hide:c2'], reason: 'the server was asked');
        await signsIn(t, c, chat, [boras('c1', bob, 1), boras('c2', cem, 2)]);
        expect(
          byKey('conversation-c2'),
          findsOneWidget,
          reason: 'before the answer',
        );
        gate.complete();
        await frames(t);
        expect(
          byKey('conversation-c2'),
          findsOneWidget,
          reason: 'after the answer',
        );
        expect(above(t, 'c1', 'c2'), isTrue);
        expect(del.calls, [
          'hide:c2',
        ], reason: 'nothing hidden under the new account');
        await t.pump(const Duration(seconds: 3));
      },
    );
  }

  testWidgets(
    'the same person signing in again sees the server list, not her changes from before',
    (t) async {
      final gate = Completer<void>();
      final pins = ChatPinFake()
        ..hold = gate
        ..writeResult = refuse;
      final chat = mayas();
      await pumpCardList(t, chat: chat, pins: pins);
      final c = appOf(t);
      chat.holding = true;
      final done = c
          .read(conversationListProvider.notifier)
          .refresh()
          .catchError((_) {});
      await frames(t);

      await openCard(t, 'c2');
      await t.tap(byKey('chat-menu-pin'));
      await frames(t);
      expect(above(t, 'c2', 'c1'), isTrue, reason: 'pinned at once');

      await signsIn(t, c, chat, [
        boras('c1', bob, 1),
        boras('c2', cem, 2),
      ], who: me);
      expect(above(t, 'c1', 'c2'), isTrue, reason: 'server list');

      chat.answerAll();
      gate.complete();
      await frames(t);
      await done;
      await frames(t);

      expect(above(t, 'c1', 'c2'), isTrue, reason: 'after the late answers');
      expect(words('bora c1'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}

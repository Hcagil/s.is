import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show conversationListProvider;
import 'package:sis/features/chat/domain/message.dart';

import '../../support/offline_app.dart' show hop;
import 'read_above_rig.dart';
import 'read_again_test.dart' show phone, start, wait, liveFails;

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  testWidgets(
    'a newer message on the server: no mark before the catch-up is through',
    (WidgetTester t) async {
      await start(t);
      await liveFails(t);
      phone.pageDelay = const Duration(seconds: 20);
      final m = Message(
        id: 'c1-missed',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'missed',
        createdAt: DateTime.now().toUtc(),
      );
      server.rows.add(m);
      phone.missed.add(m);
      phone.failMarks = 0;
      final told = server.told;
      for (var i = 0; i < 90; i++) {
        await wait(t, 1);
        if (!loaded(t).contains('c1-missed')) {
          expect(
            server.told,
            told,
            reason: 'marked before the catch-up was through',
          );
        }
      }
      expect(loaded(t), contains('c1-missed'));
      expect(server.unread, 0);
      expect(server.told, told + 1);
      await endApp(t);
    },
  );

  testWidgets(
    'the chat is left: no mark on the clock, its next opening marks it',
    (WidgetTester t) async {
      await start(t);
      await liveFails(t);
      await leave(t);
      final asks = phone.asks;
      final told = server.told;
      phone.failMarks = 0;
      await wait(t, 40);
      expect(phone.asks, asks);
      expect(server.told, told);
      await openByTap(t);
      await wait(t, 40);
      expect(server.told, told + 1);
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  testWidgets('marked unread by hand: stays unread', (WidgetTester t) async {
    await start(t);
    await liveFails(t);
    unawaited(app(t).read(conversationListProvider.notifier).markUnread('c1'));
    await hop(t);
    phone.failMarks = 0;
    final asks = phone.asks;
    final told = server.told;
    await wait(t, 40);
    expect(phone.asks, asks);
    expect(server.told, told);
    await endApp(t);
  });

  testWidgets('success the first time: one call and no clock', (
    WidgetTester t,
  ) async {
    await start(t);
    final asks = phone.asks;
    chat.deliver(
      Message(
        id: 'c1-new-1',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'live',
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await hop(t);
    await wait(t, 2);
    expect(phone.asks, asks + 1);
    expect(server.unread, 0);
    final n = chat.calls.length;
    await wait(t, 60);
    expect(phone.asks, asks + 1);
    expect(chat.calls.length, n);
    await leave(t);
    // Leaving sends its own mark, as before this change; only a clock would add more.
    final left = phone.asks;
    await wait(t, 60);
    expect(phone.asks, left);
    expect(left, lessThanOrEqualTo(asks + 2));
    await endApp(t);
  });
}

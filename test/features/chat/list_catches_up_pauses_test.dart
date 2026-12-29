// ignore_for_file: avoid_print

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'list_while_store_busy_screen_test.dart' show BusyList;
import 'list_while_store_busy_test.dart' show conv, alice, carol;
import 'list_catches_up_after_network_test.dart'
    show Server, wait, shows, startApp;

int reads(Server chat) => chat.calls.where((c) => c == 'conversations').length;

Future<(Server, StreamController<void>)> started(WidgetTester t) async {
  final chat = Server();
  chat.conversationsResult = Ok([
    conv('c1', alice, 'alice old'),
    conv('c2', carol, 'carol old'),
  ]);
  final rejoined = StreamController<void>.broadcast();
  await startApp(
    t,
    chat,
    rejoined.stream,
    BusyList()
      ..busy = false
      ..saved.clear(),
  );
  await wait(t, 3);
  return (chat, rejoined);
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await wait(t, 1);
}

void main() {
  testWidgets(
    'while behind, the list is asked again after 5, 10, 15 and 15 seconds',
    (t) async {
      final (chat, rejoined) = await started(t);
      chat.down = true;
      rejoined.add(null);
      await wait(t, 1);
      final base = reads(chat);
      final seen = <int>[];
      await wait(t, 7);
      seen.add(reads(chat) - base);
      await wait(t, 10);
      seen.add(reads(chat) - base);
      await wait(t, 15);
      seen.add(reads(chat) - base);
      await wait(t, 15);
      seen.add(reads(chat) - base);
      expect(seen, [1, 2, 3, 4]);
      await close(t);
    },
  );

  testWidgets(
    'ten minutes without internet in front, then ten in the background, then ten with a good connection',
    (t) async {
      final (chat, rejoined) = await started(t);
      chat.down = true;
      rejoined.add(null);
      await wait(t, 1);
      var base = reads(chat);
      await wait(t, 600);
      final front = reads(chat) - base;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      base = reads(chat);
      await wait(t, 600);
      final back = reads(chat) - base;
      chat.down = false;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await wait(t, 30);
      base = reads(chat);
      await wait(t, 600);
      final good = reads(chat) - base;
      print('front=$front background=$back good=$good');
      expect(front, inInclusiveRange(38, 42));
      expect(back, 0);
      expect(good, 0);
      await close(t);
    },
  );

  testWidgets(
    'opened without a connection, internet back, then a new message arrives live',
    (t) async {
      final chat = Server()..down = true;
      chat.conversationsResult = Ok([
        conv('c1', alice, 'alice old'),
        conv('c2', carol, 'carol old'),
      ]);
      final rejoined = StreamController<void>.broadcast();
      await startApp(
        t,
        chat,
        rejoined.stream,
        BusyList()
          ..busy = false
          ..saved.clear(),
      );
      await wait(t, 3);
      chat.down = false;
      await wait(t, 20);
      chat.deliver(
        Message(
          id: 'late',
          conversationId: 'c1',
          senderId: alice.userId,
          body: 'alice later',
          createdAt: DateTime.utc(2026, 3, 1, 11),
        ),
      );
      await wait(t, 3);
      shows(t, 'alice later');
      await close(t);
    },
  );
}

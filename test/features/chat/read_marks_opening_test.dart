import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show conversationListProvider, resumeSettlingProvider;
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/offline_app.dart' show hop;
import 'read_above_rig.dart';
import 'read_marks_tap_test.dart'
    show two, start, background, state, tapB, forB, chatB, expectBOpen;

/// When the new message for B arrives, seen from B's first server read.
enum When { loading, inAnswer, notInAnswer, afterRead }

Future<void> step(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 20));
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  for (final byTap in [false, true]) {
    for (final when in When.values) {
      testWidgets(
        '${byTap ? 'notification' : 'list'}, message ${when.name}: B is read once',
        (t) async {
          await start(t, false);
          if (byTap) {
            await background(t);
            state(t, AppLifecycleState.hidden);
            state(t, AppLifecycleState.inactive);
            state(t, AppLifecycleState.resumed);
          } else {
            await t.binding.handlePopRoute();
          }
          // The 500 ms wait after a return is long over.
          await hop(t);
          await hop(t);
          expect(app(t).read(resumeSettlingProvider), isFalse);

          two.ids.clear();
          two.newInAnswer = when != When.notInAnswer;
          final answer = two.holdB = Completer<void>();
          if (byTap) {
            tapB(t);
          } else {
            expect(find.byType(MessageScreen), findsNothing);
            await t.tap(byKey('conversation-$chatB'));
          }
          await t.pump();
          await t.pump(const Duration(milliseconds: 20));
          if (when == When.loading) {
            expect(loaded(t), isEmpty, reason: 'fixture: still loading');
          } else {
            for (
              var i = 0;
              i < 250 && !(loaded(t).contains('c2-0') && two.readsOfB > 0);
              i++
            ) {
              await step(t);
            }
            expect(two.readsOfB, 1, reason: 'fixture: the first read is out');
            expectBOpen(t, 'b old');
          }
          expect(chat.hasLiveListener(chatB), isTrue);
          expect(two.ids, [
            chatB,
          ], reason: 'fixture: the opening told the server before the message');
          if (when == When.afterRead) {
            answer.complete();
            await hop(t);
          }

          two.ids.clear();
          forB();
          expect(two.unreadB, 1, reason: 'fixture: not covered by the opening');
          for (var i = 0; i < 3; i++) {
            await step(t);
          }
          if (!answer.isCompleted) answer.complete();
          Finder shown() => find.descendant(
            of: find.byType(MessageScreen),
            matching: find.text('for b'),
          );
          for (var i = 0; i < 250 && shown().evaluate().isEmpty; i++) {
            await step(t);
          }
          expectBOpen(t, 'for b');
          // 2.9 s more, so the mark comes within 3 s.
          for (var i = 0; i < 4; i++) {
            await hop(t);
          }
          await t.pump(const Duration(milliseconds: 500));
          expect(
            two.unreadB,
            0,
            reason:
                'on screen in B, but the sender sees it as not read; '
                'marks since the message: ${two.ids}, '
                'reads of B: ${two.readsOfB}',
          );
          expect(two.ids, [chatB], reason: 'exactly one mark');
          final row = app(t)
              .read(conversationListProvider)
              .value!
              .firstWhere((c) => c.id == chatB);
          expect(row.unread, 0, reason: 'no badge on B');
          await endApp(t);
        },
      );
    }
  }
}

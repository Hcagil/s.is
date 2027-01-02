// Tests that reading older messages in a chat keeps them unread until the bottom,
// even after detours to other chats or leaving the chat.

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';

import '../../support/fakes.dart';
import 'chat_gap_screen_rig.dart' show expectSamePlace, place, up;
import 'profile_pages_test.dart'
    show back, bob, byKey, containerOf, openId, openTitle, settle, tapKey;
import 'reading_place_after_other_chat_test.dart'
    show arrives, readingUp, told, unread;

/// A notification opens only a real chat id.
const other = '00000000-0000-4000-8000-0000000000c2';

Finder fresh() => find.text('fresh one', findRichText: true).hitTestable();

Future<void> toB(WidgetTester t) async {
  await openTitle(t);
  await tapKey(t, 'group-member-ub');
  await tapKey(t, 'person-message');
  expect(openId(t), 'c1', reason: 'fixture: the other chat is open');
}

Future<void> backToA(WidgetTester t) async {
  await back(t);
  await back(t);
  await back(t);
}

void main() {
  // Group A
  testWidgets(
    'a notification opens another chat: the unseen message stays unread',
    (WidgetTester t) async {
      final (w, _) = await readingUp(t, detour: false);
      final n = told(w);
      w.chat.history[other] = <Message>[];
      w.chat.conversationsResult = Ok([
        ...(w.chat.conversationsResult as Ok<List<Conversation>>).value,
        const Conversation(id: other, other: bob),
      ]);
      await arrives(t, w);
      expect(unread(w), 1, reason: 'fixture: one unseen message');
      expect(told(w), n, reason: 'fixture: nothing read yet');
      (containerOf(t).read(pushSourceProvider) as PushSourceFake)
          .openConversation(other);
      await settle(t);
      await settle(t);
      await settle(t);
      await settle(t);
      expect(openId(t), other, reason: 'fixture: the other chat is open');
      expect(
        told(w),
        n,
        reason: 'opening the other chat told the server "read"',
      );
      expect(unread(w), 1, reason: 'still unread');
      await back(t);
      await settle(t);
      expect(openId(t), isNull, reason: 'fixture: back in the list');
      expect(told(w), n, reason: 'coming back told the server "read"');
      expect(unread(w), 1, reason: 'still unread in the list');
      expect(
        byKey('unread-g1'),
        findsOneWidget,
        reason: 'the number in the list',
      );
    },
  );

  // Group B
  for (final (inB, slow) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    testWidgets(
      'back ${slow ? 'while the other chat is still being marked read' : 'on a fast network'}, the message came ${inB ? 'in the other chat' : 'before'}',
      (WidgetTester t) async {
        final (w, before) = await readingUp(t, detour: false);
        final n = told(w);
        if (!inB) await arrives(t, w);
        final read = w.chat.markedRead.length;
        if (slow) w.chat.holdMarkRead();
        await toB(t);
        expect(
          w.chat.markedRead.skip(read),
          contains('c1'),
          reason: 'fixture: the other chat is being marked read',
        );
        if (inB) await arrives(t, w);
        await backToA(t);
        w.chat.releaseMarkRead();
        await settle(t);
        await settle(t);
        expect(openId(t), 'g1', reason: 'fixture: back in the first chat');
        if (up(t) < 1) {
          expect(
            fresh(),
            findsOneWidget,
            reason: 'at the bottom, but the new message is not shown',
          );
          expect(
            unread(w),
            0,
            reason: 'at the bottom, but the new message is not read',
          );
        } else {
          expect(
            place(t).keys,
            before.keys,
            reason: 'he stands elsewhere, ${up(t).round()} px from the bottom',
          );
          expectSamePlace(before, place(t));
          expect(told(w), n, reason: 'read, but he never saw it');
          expect(unread(w), 1, reason: 'still unread');
        }
      },
    );
  }

  // Test C
  testWidgets(
    'a jump to an old message, another chat and back: the unseen message stays unread',
    (WidgetTester t) async {
      final (w, _) = await readingUp(t, detour: false);
      final jump = containerOf(t)
          .read(messagesProvider.notifier)
          .jumpToAround(w.chat.history['g1']![10]);
      await settle(t);
      await jump;
      await settle(t);
      expect(
        containerOf(t).read(messagesProvider.notifier).isJumped,
        isTrue,
        reason: 'fixture: a window in the middle',
      );
      final n = told(w);
      await arrives(t, w);
      expect(unread(w), 1, reason: 'fixture: one unseen message');
      await toB(t);
      await backToA(t);
      await settle(t);
      expect(fresh(), findsNothing, reason: 'fixture: he has not seen it');
      expect(told(w), n, reason: 'read, but he never saw it');
      expect(unread(w), 1, reason: 'still unread');
    },
  );
}

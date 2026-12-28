// A quick change between chats on a slow network: the server has not yet
// answered "read" for the chat that was just left. A late answer acts only
// for the opening it belongs to.
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import 'profile_pages_test.dart'
    show back, byKey, m, openChat, openId, pumpApp, settle;
import 'quick_change_rig.dart';

void main() {
  // A) quick change between chats with different timing of the "read" answer
  for (final (name, slow, late) in [
    ('the answer comes while the third chat is open', true, false),
    ('the answer comes after the third chat was left', true, true),
    ('control: a fast network', false, false),
  ]) {
    testWidgets('back from A, a tap on C, C left; $name: A stays unread', (
      WidgetTester t,
    ) async {
      final w = SlowWorld();
      await pumpApp(t, w);
      await openChat(t, 'c1');
      await settle(t);
      if (slow) {
        await leaveSlow(t, w, 'c1');
      } else {
        await back(t);
      }
      await openChat(t, 'g1');
      expect(openId(t), 'g1', reason: 'fixture: the third chat is open');
      if (slow && !late) await answer(t, w, 'c1');
      await back(t);
      await settle(t);
      if (slow && late) await answer(t, w, 'c1');
      expect(
        find.byType(MessageScreen),
        findsNothing,
        reason: 'fixture: he stands on the list',
      );
      final n = told(w, 'c1');
      w.chat.deliver(
        m('c1-new', 'c1', 'ub', DateTime.now().toUtc(), body: 'fresh one'),
      );
      await settle(t);
      await settle(t);
      expect(told(w, 'c1'), n, reason: 'read, but he never saw it');
      expect(unread(w, 'c1'), 1, reason: 'still unread');
      expect(
        byKey('unread-c1'),
        findsOneWidget,
        reason: 'the number in the list',
      );
      expect(openId(t), isNull, reason: 'no chat is open on the list');
    });
  }

  // B) reopen a chat before the "read" answer arrives
  testWidgets(
    'back from A, A opened again before the answer: it shows its messages and can send',
    (WidgetTester t) async {
      final w = SlowWorld();
      await pumpApp(t, w);
      await openChat(t, 'c1');
      await settle(t);
      await leaveSlow(t, w, 'c1');
      await openChat(t, 'c1');
      await settle(t);
      expect(openId(t), 'c1', reason: 'fixture: A is open again');
      await answer(t, w, 'c1');
      await usable(t, w, 'c1', 'plain text');
    },
  );
}

import 'package:flutter_test/flutter_test.dart';

import 'chat_gap_screen_rig.dart';

void main() {
  for (final late in [6, 30]) {
    testWidgets(
      'the list loads again, he scrolls up, its answer comes after $late s: a live message adds nothing until the bottom',
      (WidgetTester t) async {
        await openChat(t);
        int asked() => chat.calls.where((x) => x == 'messages:c1').length;
        final n = asked();
        chat.holdMessages();
        messages().catchUp();
        await pumpUntil(t, 'asked again', () => asked() > n);
        await scrollUp(t);
        final before = shown();
        final stood = place(t);
        chat.deliver(row(120));
        for (var i = 0; i < late * 10; i++) {
          await t.pump(const Duration(milliseconds: 100));
          expect(
            shown().last,
            before.last,
            reason: 'a row came in below him after ${i * 100} ms',
          );
        }
        expectSamePlace(stood, place(t));
        chat.releaseMessages();
        await still(t);
        expect(shown().last, before.last, reason: 'nor with the answer');
        expectSamePlace(stood, place(t));
        await scrollDownToEnd(t);
        await pumpUntil(
          t,
          'the live message at the bottom',
          () => shown().last == 120,
        );
        expectNoGap(120);
      },
    );
  }
}

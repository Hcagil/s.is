// test/features/chat/chat_gap_wait_rule_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import 'chat_gap_screen_rig.dart';

int asked() => chat.calls.where((x) => x == 'messages:c1').length;
final left = <int>{};
void watchLeaving() {
  left.clear();
  var seen = <int>{};
  c.listen(messagesProvider, (_, next) {
    final now = {
      for (final m in next.value ?? const <Message>[])
        int.parse(m.id.substring(3)),
    };
    if (now.isEmpty) return;
    left.addAll(seen.difference(now));
    seen = now;
  }, fireImmediately: true);
}

/// Opens the chat, [missed] rows are missed, the app asks, the server is silent, a live row arrives.
Future<int> liveWhileAsked(WidgetTester t, int missed) async {
  await openChat(t);
  watchLeaving();
  chat.history['c1'] = rows(120 + missed);
  chat.holdMessages();
  final n = asked();
  messages().verifyNewest(force: true);
  await pumpUntil(t, 'asked', () => asked() > n);
  final live = 120 + missed;
  chat.deliver(row(live));
  await t.pump(const Duration(milliseconds: 4900));
  expect(shown().last, 119, reason: 'the live one waits for the answer');
  return live;
}

void main() {
  testWidgets(
    'the answer failed: the next live one asks again at once and all missed ones come in',
    (WidgetTester t) async {
      await openChat(t);
      watchLeaving();
      // The server is down: the read fails.
      chat.history.remove('c1');
      chat.messagesResult = const Err(
        NetworkFailure('No connection', retryable: true),
      );
      final before = asked();
      messages().verifyNewest(force: true);
      await pumpUntil(t, 'asked', () => asked() > before);
      await t.pump();
      expect(shown().last, 119, reason: 'fixture: nothing came in');
      // The server is back.
      chat.history['c1'] = rows(150);
      final failed = asked();
      chat.deliver(row(150));
      await t.pump();
      await t.pump();
      expect(asked(), greaterThan(failed), reason: 'it asks again at once');
      await pumpUntil(t, 'the live one', () => shown().last == 150);
      await still(t);
      expectNoGap(150);
      expect(left, isEmpty, reason: 'a shown row left the list');
    },
  );

  for (final missed in [0, 30, 45]) {
    testWidgets(
      '$missed missed, answer within 5 s: the live one comes with the answer',
      (WidgetTester t) async {
        final live = await liveWhileAsked(t, missed);
        chat.releaseMessages();
        await pumpUntil(t, 'the live one', () => shown().last == live);
        expectNoGap(live);
        await still(t);
        expectNoGap(live);
        expect(left, isEmpty, reason: 'a shown row left the list');
      },
    );

    testWidgets(
      '$missed missed, answer after 5 s: the live one stands, the missed ones come in above it',
      (WidgetTester t) async {
        final live = await liveWhileAsked(t, missed);
        await t.pump(const Duration(milliseconds: 200));
        await t.pump();
        expect(shown().last, live, reason: 'after 5 s it stands');
        expect(
          shown(),
          containsAll([for (var i = 100; i < 120; i++) i]),
          reason: 'what stood stays',
        );
        if (missed > 0) {
          expect(
            shown(),
            isNot(contains(120)),
            reason: 'fixture: the missed ones are still out',
          );
        }
        chat.releaseMessages();
        await pumpUntil(t, 'the missed ones', () => shown().contains(120));
        await still(t);
        expectNoGap(live);
        expect(left, isEmpty, reason: 'a shown row left the list');
      },
    );
  }
}

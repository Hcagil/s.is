// A notification opens chat A again while chat B lies on top of it: the old
// A's late "read" answer must not close the new A.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/notifications/application/push_controller.dart';

import '../../support/fakes.dart';
import 'profile_pages_test.dart'
    show
        bob,
        cem,
        containerOf,
        m,
        me,
        openChat,
        openId,
        openTitle,
        pumpApp,
        settle,
        tapKey;
import 'quick_change_rig.dart';

/// A notification opens only a real chat id.
const club2 = '00000000-0000-4000-8000-0000000000c2';

void main() {
  for (final slow in [true, false]) {
    testWidgets(
      'a notification for A while B lies on top of A, ${slow ? 'slow' : 'fast'} network: the new A shows its messages and can send',
      (WidgetTester t) async {
        final w = SlowWorld();
        w.chat.roster[club2] = [me, bob, cem];
        w.chat.history[club2] = [
          m(
            'k1',
            club2,
            'u3',
            DateTime.utc(2026, 9, 19, 11),
            body: 'hello from cem',
          ),
        ];
        w.chat.conversationsResult = Ok([
          ...(w.chat.conversationsResult as Ok<List<Conversation>>).value,
          const Conversation(id: club2, title: 'Second club', lastMessage: 'x'),
        ]);
        await pumpApp(t, w);
        await openChat(t, club2);
        await settle(t);
        await openTitle(t);
        await tapKey(t, 'group-member-ub');
        await tapKey(t, 'person-message');
        expect(openId(t), 'c1', reason: 'fixture: B lies on top of A');
        if (slow) {
          for (final id in [club2, 'c1']) {
            w.slow.gates[id] = Completer<void>();
          }
        }
        (containerOf(t).read(pushSourceProvider) as PushSourceFake)
            .openConversation(club2);
        for (var i = 0; i < 4; i++) {
          await settle(t);
        }
        if (slow) {
          expect(openId(t), club2, reason: 'fixture: A is open again');
          await answer(t, w, club2);
          await answer(t, w, 'c1');
        }
        await usable(t, w, club2, 'hello from cem');
      },
    );
  }
}

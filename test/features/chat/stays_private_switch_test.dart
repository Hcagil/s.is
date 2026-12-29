import 'package:flutter_test/flutter_test.dart' hide group;

import '../../support/stays_private_rig.dart';
import '../../support/reaction_fakes.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/reaction.dart';

Future<void> wait(WidgetTester t) async {
  await hop(t);
  await t.pump(const Duration(seconds: 10));
  await hop(t);
}

void main() {
  testWidgets(
    '1a account switched during the encrypt: no mark of the old chat for the new member',
    (WidgetTester t) async {
      final queue = HookQueue();
      final mark = Mark(private: false);
      final a = Rig(queue: queue, mark: mark);
      var switched = false;
      var callsAtSwitch = 0;
      queue.onWrite = () {
        if (!switched) {
          switched = true;
          callsAtSwitch = mark.calls.length;
          a.switchAccount();
        }
      };
      await hop(t);
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(switched, isTrue, reason: 'setup');
      expect(mark.calls.skip(callsAtSwitch), isNot(contains('markHeld:c1')));
      expect(a.plain, isEmpty);
      expect(a.enc.sends, isEmpty);
      await settle(t, a);
    },
  );

  testWidgets(
    '1b account switched during the encrypt: no mark of the old chat for the new member (clear sessions)',
    (WidgetTester t) async {
      final queue = HookQueue();
      final mark = Mark(private: false);
      final a = Rig(
        queue: queue,
        mark: mark,
        answer: (r) => r.engine.sessions.clear(),
      );
      var switched = false;
      var callsAtSwitch = 0;
      queue.onWrite = () {
        if (!switched) {
          switched = true;
          callsAtSwitch = mark.calls.length;
          a.switchAccount();
        }
      };
      await hop(t);
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(switched, isTrue, reason: 'setup');
      expect(a.engine.encrypts.length, 2, reason: 'setup');
      expect(mark.calls.skip(callsAtSwitch), isNot(contains('markHeld:c1')));
      expect(a.plain, isEmpty);
      expect(a.enc.sends, isEmpty);
      await settle(t, a);
    },
  );

  testWidgets(
    '1c account switched during the encrypt: no mark of the old chat for the new member (private mark)',
    (WidgetTester t) async {
      final queue = HookQueue();
      final mark = Mark(private: true);
      final a = Rig(
        queue: queue,
        mark: mark,
        answer: (r) => r.chat.conversationsResult = const Ok([
          Conversation(id: 'c1', title: 'Trip', other: bob),
          group,
        ]),
      );
      a.mark.onAsk = () {
        a.chat.conversationsResult = const Ok([direct, group]);
      };
      var switched = false;
      var callsAtSwitch = 0;
      queue.onWrite = () {
        if (!switched) {
          switched = true;
          callsAtSwitch = mark.calls.length;
          a.switchAccount();
        }
      };
      await hop(t);
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(switched, isTrue, reason: 'setup');
      expect(mark.calls.skip(callsAtSwitch), isNot(contains('markHeld:c1')));
      expect(a.plain, isEmpty);
      expect(a.enc.sends, isEmpty);
      await settle(t, a);
    },
  );

  testWidgets(
    '1d control, no switch: the mark is written and the text goes out locked',
    (WidgetTester t) async {
      final queue = HookQueue();
      final mark = Mark(private: false);
      final a = Rig(queue: queue, mark: mark);
      await hop(t);
      a.q.enqueue('c1', body: 'secret plan');
      await wait(t);
      expect(mark.calls, contains('markHeld:c1'));
      expect(a.enc.sends, hasLength(1));
      await settle(t, a);
    },
  );

  testWidgets('4 a reaction with an emoji and no open chat: nothing leaves', (
    WidgetTester t,
  ) async {
    final reactions = ReactionFake();
    final a = Rig(
      mark: Mark(private: false),
      extra: [reactionRepositoryProvider.overrideWithValue(reactions)],
    );
    await hop(t);
    await a.open(t, 'c1');
    a.c.listen(reactionsProvider, (_, _) {});
    await hop(t);
    a.c.read(openConversationProvider.notifier).close();
    await hop(t);
    final f = a.c.read(reactionsProvider.notifier).react('m1', '👍');
    await wait(t);
    final r = await f;
    expect(reactions.setCalls, isEmpty);
    expect(reactions.lockedCalls, isEmpty);
    expect(r, isA<Err<void>>());
    expect((r as Err<void>).failure, isA<DeniedFailure>());
    await settle(t, a);
  });

  testWidgets(
    'control: removing a reaction after the chat closed works as before (Ok, nothing sent)',
    (WidgetTester t) async {
      final reactions = ReactionFake();
      reactions.seed('c1', [
        const Reaction(messageId: 'm1', userId: 'u1', emoji: '👍'),
      ]);
      final a = Rig(
        mark: Mark(private: false),
        extra: [reactionRepositoryProvider.overrideWithValue(reactions)],
      );
      await hop(t);
      await a.open(t, 'c1');
      a.c.listen(reactionsProvider, (_, _) {});
      await hop(t);
      a.c.read(openConversationProvider.notifier).close();
      await hop(t);
      final f = a.c.read(reactionsProvider.notifier).react('m1', null);
      await wait(t);
      final r = await f;
      expect(reactions.setCalls, isEmpty);
      expect(r, isA<Ok<void>>());
      await settle(t, a);
    },
  );
}

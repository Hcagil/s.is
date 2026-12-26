// A locked poll in a real MessageScreen: it looks and works like any other
// poll, and nothing of it reaches the ordinary poll repository. Offline
// included: what it shows is on the phone.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/locked_votes.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/ballot_fakes.dart';
import '../../support/chat_launcher.dart';
import '../../support/fakes.dart';
import '../../support/poll_fakes.dart';

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  late MemoryBallotStore store;
  late LockedVoteFake server;
  late BallotLocker locker;
  late PollFake ordinary;

  setUp(() {
    store = MemoryBallotStore();
    server = LockedVoteFake();
    locker = BallotLocker();
    ordinary = PollFake();
  });

  void bobChose(Set<int> choices, {bool closed = false}) =>
      store.rows[('m1', 'u2')] = PollBallot(
        messageId: 'm1',
        userId: 'u2',
        seq: 1,
        choices: choices,
        closed: closed,
      );

  Future<void> show(
    WidgetTester t, {
    String from = 'u2',
    bool multiple = false,
    bool anonymous = false,
  }) async {
    await pumpLauncher(
      t,
      (context, ref) => openConversation(context, ref, 'c1', title: 'Bob'),
      chat: ChatFake(self: me.userId)
        ..history['c1'] = [
          Message(
            id: 'm1',
            conversationId: 'c1',
            senderId: from,
            body: 'Lunch?',
            createdAt: DateTime.now(),
            poll: true,
            lockedPoll: PollDraft(
              question: 'Lunch?',
              options: const ['Pizza', 'Soup'],
              multiple: multiple,
              anonymous: anonymous,
            ),
          ),
        ]
        ..roster['c1'] = [me, bob]
        ..membersResult = const Ok([bob])
        ..conversationsResult = const Ok([Conversation(id: 'c1', other: bob)]),
      polls: ordinary,
      overrides: [
        ballotStoreProvider.overrideWithValue(store),
        lockedVoteRepositoryProvider.overrideWithValue(server),
        textLockerProvider.overrideWithValue(locker),
      ],
    );
    await t.pumpAndSettle();
    expect(k('poll-m1'), findsOneWidget);
  }

  tearDown(() {
    expect(ordinary.voteCalls, isEmpty);
    expect(ordinary.closeCalls, isEmpty);
    expect(ordinary.loadCalls, isEmpty);
    expect(ordinary.pollCalls, isEmpty);
  });

  testWidgets('one tap votes on the same frame and shows the result', (
    t,
  ) async {
    bobChose({1});
    await show(t);
    expect(find.text('Pizza'), findsOneWidget);
    expect(k('poll-bar-m1:0'), findsNothing, reason: 'results before voting');
    await t.tap(k('poll-option-m1:0'));
    await t.pump();
    expect(k('poll-mine-m1:0'), findsOneWidget);
    expect(find.text('50%'), findsNWidgets(2));
    await t.pumpAndSettle();
    expect(server.casts.single.$1, 'm1');
    expect(locker.ballots.single.choices, {0});
    expect(k('poll-mine-m1:0'), findsOneWidget);
  });

  testWidgets('several answers, then one less', (t) async {
    await show(t, multiple: true);
    await t.tap(k('poll-option-m1:0'));
    await t.tap(k('poll-option-m1:1'));
    await t.pumpAndSettle();
    expect(server.casts, isEmpty);
    await t.tap(k('poll-vote-m1'));
    await t.pumpAndSettle();
    await t.tap(k('poll-option-m1:0'));
    await t.pumpAndSettle();
    expect(
      [for (final b in locker.ballots) b.choices],
      [
        {0, 1},
        {1},
      ],
    );
    expect(k('poll-mine-m1:0'), findsNothing);
    expect(k('poll-mine-m1:1'), findsOneWidget);
  });

  testWidgets('a vote that did not go is taken back and says why', (t) async {
    server.answer = () => const Err(DeniedFailure());
    await show(t);
    await t.tap(k('poll-option-m1:0'));
    await t.pumpAndSettle();
    expect(k('poll-mine-m1:0'), findsNothing);
    expect(find.text(const DeniedFailure().message), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('retract from the menu', (t) async {
    store.rows[('m1', 'u1')] = const PollBallot(
      messageId: 'm1',
      userId: 'u1',
      seq: 1,
      choices: {0},
    );
    await show(t);
    expect(k('poll-mine-m1:0'), findsOneWidget);
    await t.longPress(k('message-m1'));
    await t.pumpAndSettle();
    for (final key in ['menu-forward', 'menu-edit', 'menu-copy']) {
      expect(k(key), findsNothing);
    }
    expect(k('menu-stop-poll'), findsNothing);
    await t.tap(k('menu-retract-vote'));
    await t.pumpAndSettle();
    expect(locker.ballots.single.choices, isEmpty);
    expect(k('poll-mine-m1:0'), findsNothing);
  });

  testWidgets('the sender stops it: the ballot says so and what it counted', (
    t,
  ) async {
    bobChose({1});
    await show(t, from: 'u1');
    await t.longPress(k('message-m1'));
    await t.pumpAndSettle();
    await t.tap(k('menu-stop-poll'));
    await t.pumpAndSettle();
    await t.tap(k('stop-poll-confirm'));
    await t.pumpAndSettle();
    expect(find.text('Final results'), findsOneWidget);
    expect(locker.ballots.single.closed, isTrue);
    expect(locker.ballots.single.counted, {1});
    expect(find.text('100%'), findsOneWidget);
    expect(t.widget<InkWell>(k('poll-option-m1:0')).onTap, isNull);
    expect(server.casts, hasLength(1));
  });

  testWidgets('who voted is read from the phone, not for an anonymous one', (
    t,
  ) async {
    bobChose({1}, closed: true);
    await show(t);
    await t.tap(k('poll-view-votes-m1'));
    await t.pumpAndSettle();
    expect(k('poll-voter-m1:1-u2'), findsOneWidget);
  });

  testWidgets('an anonymous poll offers no list of voters', (t) async {
    bobChose({1}, closed: true);
    await show(t, anonymous: true);
    expect(k('poll-view-votes-m1'), findsNothing);
    expect(find.text('100%'), findsOneWidget);
  });
}

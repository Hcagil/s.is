// What is locked for a vote (encodePollBallot / decodePollBallot) and the
// tally both phones build from the ballots (LockedPolls.of).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/features/chat/domain/reaction_envelope.dart';

const ann = '11111111-1111-4111-8111-111111111111';
const bob = '22222222-2222-4222-8222-222222222222';
const eve = '33333333-3333-4333-8333-333333333333';
const id = '00000000-0000-4000-8000-000000000001';

PollBallot say(
  String user, {
  int seq = 1,
  Set<int> choices = const {},
  bool closed = false,
  Set<int> counted = const {},
  PollTotals? totals,
}) => PollBallot(
  messageId: id,
  userId: user,
  seq: seq,
  choices: choices,
  closed: closed,
  counted: counted,
  totals: totals,
);

/// ann's poll with three answers.
Message poll({bool multiple = false, bool anonymous = false}) => Message(
  id: id,
  conversationId: 'c',
  senderId: ann,
  body: 'Lunch?',
  createdAt: DateTime(2026),
  poll: true,
  lockedPoll: PollDraft(
    question: 'Lunch?',
    options: const ['Pizza', 'Soup', 'Fish'],
    multiple: multiple,
    anonymous: anonymous,
  ),
);

Poll seenBy(String me, Message m, List<PollBallot> ballots) => LockedPolls(
  me: me,
  peer: me == ann ? bob : ann,
  ballots: {
    id: {for (final b in ballots) b.userId: b},
  },
).of(m)!;

List<int> counts(Poll p) => [for (final o in p.options) o.votes];

void main() {
  group('the envelope', () {
    test('has one length whatever is said', () {
      final all = {for (var i = 0; i < pollMaxOptions; i++) i};
      for (final b in [
        say(ann),
        say(ann, choices: {0}),
        say(ann, choices: {11}),
        say(ann, choices: all),
        say(ann, choices: all, closed: true, counted: all),
        say(
          ann,
          choices: all,
          closed: true,
          totals: (votes: List.filled(pollMaxOptions, 1001), voters: 1001),
        ),
        say(ann, seq: DateTime(2200).millisecondsSinceEpoch, closed: true),
      ]) {
        final text = encodePollBallot(b);
        expect(utf8.encode(text), hasLength(pollBallotBytes));
        final back = decodePollBallot(text, messageId: id, userId: ann)!;
        expect(back.seq, b.seq);
        expect(back.choices, b.choices);
        expect(back.closed, b.closed);
        expect(back.totals?.votes, b.totals?.votes);
        expect(back.totals?.voters, b.totals?.voters);
        expect(back.counted, b.counted);
      }
    });

    test('opens only for its own message and voter, and as nothing else', () {
      final text = encodePollBallot(say(ann, choices: {1}));
      expect(decodePollBallot(text, messageId: id, userId: bob), isNull);
      expect(decodePollBallot(text, messageId: 'x', userId: ann), isNull);
      expect(decodeEnvelope(text, id), isNull);
      expect(decodeReactionEnvelope(text, messageId: id, userId: ann), isNull);
      for (final other in [
        encodeEnvelope(id: id, text: 'hi'),
        encodeReactionEnvelope(messageId: id, userId: ann, emoji: '👍'),
        'no json',
        '[]',
      ]) {
        expect(decodePollBallot(other, messageId: id, userId: ann), isNull);
      }
    });

    test('a value this app would not send is refused', () {
      final good = jsonDecode(encodePollBallot(say(ann, choices: {1}))) as Map;
      for (final (key, value) in [
        ('n', 0),
        ('n', '1'),
        ('c', -1),
        ('c', 1 << pollMaxOptions),
        ('c', 1.5),
        ('x', 1),
        ('r', 2), // counted without closing
        ('r', null),
        ('v', 2),
      ]) {
        final bad = jsonEncode({...good, key: value});
        expect(
          decodePollBallot(bad, messageId: id, userId: ann),
          isNull,
          reason: '$key = $value',
        );
      }
    });
  });

  group('the tally', () {
    test('is the same on both phones, each with its own choice marked', () {
      final said = [
        say(ann, choices: {0}),
        say(bob, choices: {0, 2}),
      ];
      final a = seenBy(ann, poll(multiple: true), said);
      final b = seenBy(bob, poll(multiple: true), said);
      expect(counts(a), [2, 0, 1]);
      expect(counts(b), [2, 0, 1]);
      expect((a.voters, b.voters), (2, 2));
      expect(a.mine, {'$id:0'});
      expect(b.mine, {'$id:0', '$id:2'});
      expect(a.votes, hasLength(3));
    });

    test('only the two members of the chat count', () {
      final p = seenBy(ann, poll(), [
        say(bob, choices: {1}),
        say(eve, choices: {2}),
      ]);
      expect(counts(p), [0, 1, 0]);
      expect(p.voters, 1);
    });

    test('a choice the poll does not allow is no vote', () {
      expect(
        seenBy(ann, poll(), [
          say(bob, choices: {0, 1}),
        ]).voters,
        0,
      );
      expect(
        seenBy(ann, poll(multiple: true), [
          say(bob, choices: {3}),
        ]).voters,
        0,
      );
    });

    test('only the sender closes', () {
      expect(seenBy(ann, poll(), [say(bob, closed: true)]).closed, isFalse);
      expect(seenBy(bob, poll(), [say(ann, closed: true)]).closed, isTrue);
    });

    test('a vote that crossed the closing leaves one result, not two', () {
      final closing = say(ann, choices: {0}, closed: true, counted: {1});
      final late = say(bob, seq: 9, choices: {2});
      final a = seenBy(ann, poll(), [closing]);
      final b = seenBy(bob, poll(), [closing, late]);
      expect(counts(a), [1, 1, 0]);
      expect(counts(b), [1, 1, 0]);
      expect(b.mine, {'$id:1'});
    });

    test('an anonymous poll names nobody but me', () {
      final p = seenBy(ann, poll(anonymous: true), [
        say(ann, choices: {0}),
        say(bob, choices: {1}),
      ]);
      expect(p.voters, 2);
      expect([for (final v in p.votes!) v.userId], [ann]);
    });

    group('in a group', () {
      LockedPolls all(String me, List<PollBallot> ballots) => LockedPolls(
        me: me,
        group: true,
        ballots: {
          id: {for (final b in ballots) b.userId: b},
        },
      );

      test('every member counts', () {
        final p = all(bob, [
          say(ann, choices: {0}),
          say(bob, choices: {1}),
          say(eve, choices: {1}),
        ]).of(poll())!;
        expect(counts(p), [1, 2, 0]);
        expect(p.voters, 3);
        expect(p.mine, {'$id:1'});
        expect(p.votes!.map((v) => v.userId), [ann, bob, eve]);
      });

      test('anonymous: counted, and nobody but me named', () {
        final p = all(bob, [
          say(bob, choices: {1}),
          say(eve, choices: {1}),
        ]).of(poll(anonymous: true))!;
        expect(counts(p), [0, 2, 0]);
        expect(p.votes!.map((v) => v.userId), [bob]);
      });

      test('the sender closes it, with one result for everybody', () {
        final before = all(ann, [
          say(ann, choices: {0}),
          say(bob, choices: {1}),
        ]);
        final closing = say(
          ann,
          seq: 2,
          choices: {0},
          closed: true,
          totals: before.totalsOf(poll()),
        );
        for (final said in [
          [closing],
          [
            closing,
            say(bob, seq: 9, choices: {2}),
          ],
          [
            closing,
            say(bob, choices: {1}),
            say(eve, choices: {2}),
          ],
        ]) {
          final p = all(eve, said).of(poll())!;
          expect(p.closed, isTrue);
          expect(counts(p), [1, 1, 0]);
          expect(p.voters, 2);
        }
        expect(all(ann, [say(bob, closed: true)]).of(poll())!.closed, isFalse);
      });

      test('totals that cannot be are refused', () {
        final good = encodePollTotals((votes: [1, 2], voters: 2))!;
        expect(decodePollTotals(good)!.votes.take(2), [1, 2]);
        for (final bad in [
          null,
          5,
          '',
          good.substring(2),
          '${good}00',
          good.toUpperCase().replaceFirst('0', '-'),
          encodePollTotals((votes: [3], voters: 2)),
        ]) {
          expect(decodePollTotals(bad), isNull);
        }
      });
    });

    test('a message that is no locked poll has none', () {
      final text = Message(
        id: id,
        conversationId: 'c',
        senderId: ann,
        body: 'hi',
        createdAt: DateTime(2026),
        poll: true,
      );
      expect(const LockedPolls(me: ann, peer: bob).of(text), isNull);
    });
  });
}

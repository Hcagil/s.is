import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

import 'package:sis/features/admin_panels/domain/admin_answer.dart';

final r = LinksRig();
const a = 'Q-M-00001';
const b = 'Q-M-00002';

void main() {
  setUp(r.setUp);

  // Scene 1
  linksScene(
    r,
    'number page before Send: counts right, Send for the saved answer',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $b'),
        r.q.q(a, conv: 'c1', at: 3),
        r.q.q(b, at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.talk(t, 'c1');
      await r.tapLink(t, b, within: 'admin-msg-m1');
      await r.q.pick(t, 'a');
      expect(
        find.textContaining('0 of 0'),
        findsNothing,
        reason: 'counts before send',
      );
      expect(
        find.text('Send (1)'),
        findsOneWidget,
        reason: 'Send for the saved answer',
      );
    },
  );

  // Scene 1b
  linksScene(
    r,
    'number page after Send: counts right and nothing is left to send',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $b'),
        r.q.q(a, conv: 'c1', at: 3),
        r.q.q(b, at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.talk(t, 'c1');
      await r.tapLink(t, b, within: 'admin-msg-m1');
      await r.q.pick(t, 'a');
      await t.tap(find.text('Send (1)'));
      await r.go(t);
      expect(
        r.q.repo.sent
            .where((m) => m.containsKey('answer'))
            .map((m) => m['answer'])
            .toList(),
        ['a'],
        reason: 'sent',
      );
      await r.q.deliver(t, [
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2'),
      ]);
      expect(
        find.textContaining('0 of 0'),
        findsNothing,
        reason: 'counts after send',
      );
      expect(
        find.textContaining('Send ('),
        findsNothing,
        reason: 'nothing left to send',
      );
    },
  );

  // Scene 2
  linksScene(
    r,
    'Talk in the Box from Questions with a chat in between opens the new chat',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $b'),
        r.q.q(a, conv: 'c1', at: 3),
        r.q.q(b, at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.q.openRow(t, a);
      await r.tapKey(t, 'admin-question-conv-$a');
      await r.tapLink(t, b, within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-question-talk-$b');
      await r.q.deliver(t, [
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2'),
      ]);
      await r.change(t, items: [convOf('c2')]);
      expect(byK('admin-talk-back'), findsOneWidget, reason: 'a chat is open');
      expect(
        find.text('Topic c2'),
        findsWidgets,
        reason: 'the new conversation appears',
      );
    },
  );

  // Scene 3
  linksScene(
    r,
    'the new chat has the question as its title until the real one arrives',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $b'),
        r.q.q(a, conv: 'c1', at: 3),
        r.q.q(b, at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.q.openRow(t, a);
      await r.tapKey(t, 'admin-question-conv-$a');
      await r.tapLink(t, b, within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-question-talk-$b');
      await r.q.deliver(t, [
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2'),
      ]);
      expect(
        byK('admin-talk-back'),
        findsOneWidget,
        reason: 'the new chat opened',
      );
      expect(
        find.textContaining('text $b'),
        findsWidgets,
        reason: 'stand-in title',
      );
      await r.change(t, items: [convOf('c2')]);
      expect(find.text('Topic c2'), findsWidgets, reason: 'real title');
    },
  );

  // Scene 4
  linksScene(
    r,
    'Talk in the Box from a number page in a Talk chat opens the new chat once, Back returns to the chat',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $b'),
        r.q.q(a, conv: 'c1', at: 3),
        r.q.q(b, at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.talk(t, 'c1');
      await r.tapLink(t, b, within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-question-talk-$b');
      await r.q.deliver(t, [
        AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2'),
      ]);
      await r.change(t, items: [convOf('c2')]);
      expect(find.text('Topic c2'), findsWidgets, reason: 'new chat');
      await r.back(t);
      expect(
        byK('admin-msg-m1'),
        findsOneWidget,
        reason: 'Back returns to the chat where the number was tapped',
      );
    },
  );
}

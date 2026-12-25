import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../application/admin_fakes.dart';


final r = LinksRig();
const a = 'Q-M-00001';
const b = 'Q-M-00002';

void main() {
  setUp(r.setUp);

  linksScene(
    r,
    'Send delivers what was there at the tap, a change on an upper page stays out',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $a and $b'),
        r.q.q(a, topic: 'chat', sub: 's1', conv: 'c1', at: 3),
        r.q.q(b, topic: 'chat', sub: 's1', conv: 'c1', at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));

      await r.q.openRow(t, a);
      await r.q.pick(t, 'a');
      await r.q.pick(t, 'a');

      final gate = Completer<void>();
      r.q.repo.slowSend = gate;

      await r.tapKey(t, 'admin-send');
      await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
      await r.go(t);
      await r.tapKey(t, 'admin-question-conv-$a');
      await r.tapLink(t, b, within: 'admin-msg-m1');
      await r.q.pick(t, 'b');
      gate.complete();
      await r.go(t);

      final answers = r.q.repo.sent
          .where((m) => m.containsKey('answer'))
          .toList();
      expect(answers.map((m) => m['answer']).toList(), [
        'a',
        'a',
      ], reason: 'what was there at the tap goes out, b does not');

      await r.q.deliver(t, [okResult(1, 1), okResult(1, 2)]);
      expect(
        r.q.repo.sent.where((m) => m['answer'] == 'b'),
        isEmpty,
        reason: 'b is never sent',
      );
    },
  );

  linksScene(r, 'a slow Send does not close the chat opened meanwhile', (
    t,
  ) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Please decide $a and $b'),
      r.q.q(a, topic: 'chat', sub: 's1', conv: 'c1', at: 3),
      r.q.q(b, topic: 'chat', sub: 's1', conv: 'c1', at: 2),
    ]);
    await r.open(t, size: const Size(411, 1400));

    await r.q.openRow(t, a);
    await r.q.pick(t, 'a');
    await r.q.pick(t, 'a');

    final gate = Completer<void>();
    r.q.repo.slowSend = gate;

    await r.tapKey(t, 'admin-send');
    await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await r.go(t);
    await r.tapKey(t, 'admin-question-conv-$a');
    expect(byK('admin-talk-back'), findsOneWidget, reason: 'setup: chat open');

    gate.complete();
    await r.go(t);
    await r.q.deliver(t, [okResult(1, 1), okResult(1, 2)]);
    expect(
      byK('admin-talk-back'),
      findsOneWidget,
      reason: 'the chat opened meanwhile stays',
    );
  });

  linksScene(
    r,
    'a slow Talk in the Box does not close the chat opened meanwhile',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $a and $b'),
        r.q.q(a, topic: 'chat', sub: 's1', conv: 'c1', at: 3),
        r.q.q(b, topic: 'chat', sub: 's1', conv: 'c1', at: 2),
      ]);
      await r.open(t, size: const Size(411, 1400));

      await r.q.openRow(t, a);

      final gate = Completer<void>();
      r.q.repo.slowSend = gate;

      await r.tapKey(t, 'admin-question-talk-$a');
      await r.tapKey(t, 'admin-question-conv-$a');
      expect(
        byK('admin-talk-back'),
        findsOneWidget,
        reason: 'setup: chat open',
      );

      gate.complete();
      await r.go(t);
      await r.q.deliver(t, [okResult(1, 1)]);
      expect(
        byK('admin-msg-m1'),
        findsOneWidget,
        reason: 'the chat opened meanwhile was not closed',
      );
      await t.pump(const Duration(seconds: 40));
    },
  );

  linksScene(
    r,
    'number page: a slow Send does not close the chat opened meanwhile',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $a'),
        r.q.q(a, conv: 'c1'),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.talk(t, 'c1');
      await r.tapLink(t, a, within: 'admin-msg-m1');
      await r.q.pick(t, 'a');
      await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
      await r.go(t);
      final gate = Completer<void>();
      r.q.repo.slowSend = gate;
      await r.tapKey(t, 'admin-send');
      await r.tapKey(t, 'admin-question-conv-$a');
      expect(
        byK('admin-talk-back'),
        findsOneWidget,
        reason: 'setup: chat open',
      );
      gate.complete();
      await r.go(t);
      await r.q.deliver(t, [okResult(1, 1)]);
      expect(
        byK('admin-talk-back'),
        findsOneWidget,
        reason: 'the chat opened meanwhile stays',
      );
      await t.pump(const Duration(seconds: 40));
    },
    semantics: false,
  );

  linksScene(
    r,
    'number page: a slow Talk in the Box does not close the chat opened meanwhile',
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $a'),
        r.q.q(a, conv: 'c1'),
      ]);
      await r.open(t, size: const Size(411, 1400));
      await r.talk(t, 'c1');
      await r.tapLink(t, a, within: 'admin-msg-m1');
      final gate = Completer<void>();
      r.q.repo.slowSend = gate;
      await r.tapKey(t, 'admin-question-talk-$a');
      await r.tapKey(t, 'admin-question-conv-$a');
      expect(
        byK('admin-talk-back'),
        findsOneWidget,
        reason: 'setup: chat open',
      );
      gate.complete();
      await r.go(t);
      await r.q.deliver(t, [okResult(1, 1)]);
      expect(
        byK('admin-talk-back'),
        findsOneWidget,
        reason: 'the chat opened meanwhile stays',
      );
      await t.pump(const Duration(seconds: 40));
    },
    semantics: false,
  );
}

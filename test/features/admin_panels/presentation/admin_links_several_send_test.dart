import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_answer_scene.dart' show HeldAnswerRepo;
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const ids = ['Q-M-00001', 'Q-M-00002', 'Q-M-00003'];

/// Several answers sent from a page that a number in Talk opened.
void main() {
  final r = LinksRig();
  setUp(() {
    r.setUp();
    r.q.repo = HeldAnswerRepo();
    r.q.rebuild();
  });

  HeldAnswerRepo repo() => r.q.repo as HeldAnswerRepo;

  AdminItem question(int i, {bool waiting = false, int seq = 1}) => r.q.q(
    ids[i],
    topic: 'chat',
    sub: 's1',
    conv: 'c1',
    at: 9 - i,
    answers: ['yes $i', 'no $i'],
    waiting: waiting,
    seq: seq,
  );

  List<Object?> answered() => [
    for (final m in repo().sent)
      if (m.containsKey('answer')) m['id'],
  ];

  Finder textOf(int i) => find.text('text ${ids[i]}').hitTestable();

  /// Question [i] is on screen: at once, or by way of the conversation.
  Future<void> show(WidgetTester t, int i) async {
    if (textOf(i).evaluate().isEmpty) {
      if (byK('admin-questions-back').evaluate().isNotEmpty) await r.back(t);
      await r.tapLink(t, ids[i], within: 'admin-msg-m1');
    }
    expect(textOf(i), findsOneWidget, reason: 'setup: ${ids[i]} is shown');
  }

  Future<void> openTalk(WidgetTester t, int count) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Decide ${ids.join(' and ')}'),
      for (var i = 0; i < count; i++) question(i),
    ]);
    await r.open(t);
    await r.talk(t, 'c1');
  }

  for (var last = 0; last < 3; last++) {
    linksScene(
      r,
      'three answers sent from a page opened by a link with ${ids[last]} on screen: marked as waiting on the way, all three are sent once',
      semantics: false,
      (t) async {
        await openTalk(t, 3);
        for (var i in [(last + 1) % 3, (last + 2) % 3, last]) {
          await show(t, i);
          await r.q.pick(t, 'yes $i');
        }
        await show(t, last);
        final gate = Completer<void>();
        repo().gate = gate;
        await t.tap(byK('admin-send').hitTestable());
        await t.pump(const Duration(milliseconds: 100));
        expect(
          answered(),
          hasLength(1),
          reason: 'setup: the first is on its way',
        );
        final first = ids.indexOf(answered().first! as String);
        await r.change(t, items: [question(first, waiting: true, seq: 20)]);
        expect(t.takeException(), isNull);
        gate.complete();
        repo().gate = null;
        await r.go(t, 20);
        expect(answered().toSet(), ids.toSet(), reason: 'none is dropped');
        expect(answered(), hasLength(3), reason: 'each once');
      },
    );
  }

  linksScene(
    r,
    'a question answered somewhere else turns read only on a page opened by a link',
    semantics: false,
    (t) async {
      await openTalk(t, 1);
      await show(t, 0);
      expect(
        byK('admin-question-choice-${ids[0]}-0'),
        findsOneWidget,
        reason: 'setup: open',
      );
      await r.change(t, items: [question(0, waiting: true, seq: 20)]);
      expect(textOf(0), findsOneWidget);
      expect(byK('admin-question-choice-${ids[0]}-0'), findsNothing);
      expect(byK('admin-send'), findsNothing);
      expect(answered(), isEmpty);
    },
  );
}

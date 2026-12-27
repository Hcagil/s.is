import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';
const line = 'admin-question-conv-$id';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  /// 80 messages in c1; number 40 names the question.
  List<AdminItem> messages() => [
    for (var i = 0; i < 80; i++)
      says(
        'c1',
        'm$i',
        i == 40 ? 'Please decide $id' : 'line $i',
        at: 1000 + i,
        seq: 2 + i,
      ),
  ];

  final kinds = <String, AdminItem Function()>{
    'an open question': () => r.q.q(id, conv: 'c1'),
    'a decided question': () => decided(id, conv: 'c1'),
  };

  /// Scrolls up in the conversation until message 40 is in view.
  Future<void> scrollToAsking(WidgetTester t) async {
    await t.dragUntilVisible(
      byK('admin-msg-m40').hitTestable(),
      find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
          )
          .hitTestable()
          .first,
      const Offset(0, 150),
      maxIteration: 200,
    );
    await r.go(t);
    expect(
      r.offsetOf(t, 'Please decide'),
      greaterThan(200),
      reason: 'setup: scrolled',
    );
  }

  for (final MapEntry(key: kind, value: make) in kinds.entries) {
    linksScene(
      r,
      'points 7, 10: Back from $kind: same conversation, same place, typed text kept, three times',
      (t) async {
        r.load([convOf('c1'), ...messages(), make()]);
        await r.open(t);
        await r.talk(t, 'c1');
        await r.type(t, 'half typed');
        await scrollToAsking(t);
        final offset = r.offsetOf(t, 'Please decide');
        final y = r.yOf(t, 'Please decide');
        for (var i = 0; i < 3; i++) {
          await r.tapLink(t, id, within: 'admin-msg-m40');
          expect(byK('admin-questions-back'), findsOneWidget);
          if (i.isEven) {
            await r.back(t);
          } else {
            await r.tapKey(t, 'admin-questions-back');
          }
          expect(byK('admin-questions-back'), findsNothing);
          expect(r.offsetOf(t, 'Please decide'), closeTo(offset, 0.5));
          expect(r.yOf(t, 'Please decide'), closeTo(y, 0.5));
          expect(r.box(t), 'half typed');
        }
      },
    );
  }

  linksScene(
    r,
    'point 10: question and conversation open over each other again and again, and every Back goes one page back',
    semantics: false,
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Please decide $id'),
        r.q.q(id, conv: 'c1'),
      ]);
      await r.open(t);
      await r.talk(t, 'c1');
      for (var i = 0; i < 3; i++) {
        await r.tapLink(t, id, within: 'admin-msg-m1');
        expect(byK('admin-questions-back'), findsOneWidget);
        await r.tapKey(t, line);
        expect(byK('admin-msg-m1'), findsOneWidget);
      }
      for (var i = 0; i < 3; i++) {
        await r.back(t);
        expect(byK('admin-questions-back'), findsOneWidget);
        await r.back(t);
        expect(byK('admin-questions-back'), findsNothing);
        expect(byK('admin-msg-m1'), findsOneWidget);
      }
    },
  );

  linksScene(
    r,
    'point 13: without a connection links, questions and the Talk line work',
    semantics: false,
    (t) async {
      r.load([
        convOf('c1'),
        says('c1', 'm1', 'Decide $id and Q-M-00002'),
        r.q.q(id, conv: 'c1'),
        decided('Q-M-00002', conv: 'c1'),
      ]);
      await r.open(t);
      await r.talk(t, 'c1');
      r.q.repo.statusResult = const Err(NetworkFailure('x'));
      r.q.repo.sendResult = const Err(NetworkFailure('x'));
      await r.q.advance(t, const Duration(seconds: 30));
      await r.go(t);
      expect(
        byK('admin-conn-offline'),
        findsOneWidget,
        reason: 'setup: offline',
      );
      for (final n in [id, 'Q-M-00002']) {
        await r.tapLink(t, n, within: 'admin-msg-m1');
        expect(find.text('text $n'), findsOneWidget);
        await r.tapKey(t, 'admin-question-conv-$n');
        expect(byK('admin-msg-m1'), findsOneWidget);
        expect(byK('admin-questions-back'), findsNothing);
        await r.back(t);
        await r.back(t);
      }
      expect(byK('admin-msg-m1'), findsOneWidget);
      expect(r.q.repo.sent, isEmpty);
    },
  );

  linksScene(
    r,
    'point 13: a conversation opened from a question is not marked as read',
    semantics: false,
    (t) async {
      r.load([
        convOf('c1', mat: 20, seen: 0),
        convOf('c2', mat: 20, seen: 0),
        says('c1', 'm1', 'Please decide $id', at: 20),
        says('c2', 'n1', 'other', at: 20),
        r.q.q(id, conv: 'c1'),
      ]);
      await r.open(t);
      await r.q.openRow(t, id);
      await r.tapKey(t, line);
      expect(byK('admin-msg-m1'), findsOneWidget);
      await r.go(t, 40);
      expect(r.sentKinds, isEmpty);
      await r.back(t);
      await r.back(t);
      await r.talk(t, 'c2');
      await r.go(t, 40);
      expect(r.sentKinds, [
        'read',
      ], reason: 'opened from the Talk list it is marked');
    },
  );

  linksScene(
    r,
    'point 13: opening a conversation whose messages are missing asks for its history once and for nothing else',
    semantics: false,
    (t) async {
      r.load([convOf('c1', histAt: null), r.q.q(id, conv: 'c1')]);
      await r.open(t);
      await r.q.openRow(t, id);
      expect(r.q.repo.sent, isEmpty);
      for (var i = 0; i < 2; i++) {
        await r.tapKey(t, line);
        expect(byK('admin-talk-back'), findsOneWidget);
        await r.back(t);
      }
      expect(r.sentKinds, ['history']);
    },
  );
}

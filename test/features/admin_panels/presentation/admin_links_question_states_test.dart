import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/shown_ids.dart';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  const id = 'Q-M-00001';

  Future<void> show(WidgetTester t, List<AdminItem> items) async {
    r.load([convOf('c1'), says('c1', 'm1', 'Decide $id'), ...items]);
    await r.open(t, size: const Size(411, 1400));
    await r.talk(t, 'c1');
  }

  Future<void> tapIt(WidgetTester t) =>
      r.tapLink(t, id, within: 'admin-msg-m1');

  void readOnly() {
    expect(byK('admin-question-choice-$id-0'), findsNothing);
    expect(byK('admin-question-choice-$id-other'), findsNothing);
    expect(byK('admin-question-text-$id'), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(byK('admin-send'), findsNothing);
    expect(byK('admin-question-talk-$id'), findsNothing);
  }

  linksScene(
    r,
    'point 4: an open question opens on the same page as from the Questions tab',
    (t) async {
      await show(t, [r.q.q(id)]);
      Set<String> pageKeys() => find
          .byWidgetPredicate((w) => w.key is ValueKey<String>)
          .evaluate()
          .map((e) => (e.widget.key! as ValueKey<String>).value)
          .where((k) => k.startsWith('admin-question'))
          .toSet();
      await tapIt(t);
      expect(byK('admin-question-choice-$id-0'), findsOneWidget);
      final fromLink = pageKeys();
      final linkTexts = spansOnScreen(t).map((s) => s.text).toList();
      await r.back(t);
      await r.q.tapTab(t, 'Questions');
      await r.q.openRow(t, id);
      await r.go(t);
      expect(pageKeys(), fromLink);
      expect(spansOnScreen(t).map((s) => s.text).toList(), linkTexts);
    },
  );

  linksScene(
    r,
    'point 4: the answer chosen on that page is the draft of the Questions tab',
    (t) async {
      await show(t, [r.q.q(id)]);
      await tapIt(t);
      await r.q.pick(t, 'b');
      await r.back(t);
      await r.q.tapTab(t, 'Questions');
      expect(byK('admin-question-saved-$id'), findsOneWidget);
      expect(r.q.repo.sent.any((m) => m.containsKey('answer')), isFalse);
    },
  );

  linksScene(
    r,
    'point 5: a decided question opens read only with your answer',
    (t) async {
      await show(t, [decided(id, answer: 'take the blue one', conv: 'c1')]);
      await tapIt(t);
      expect(find.text('text $id'), findsOneWidget);
      expect(find.text('Your answer'), findsOneWidget);
      expect(
        find.descendant(
          of: byK('admin-decided-answer'),
          matching: find.text('take the blue one'),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      readOnly();
    },
  );

  linksScene(r, 'point 5: a question closed without an answer says so', (
    t,
  ) async {
    await show(t, [decided(id, state: 'closed')]);
    await tapIt(t);
    expect(find.text('Closed without an answer'), findsOneWidget);
    expect(find.text('Your answer'), findsNothing);
    readOnly();
  });

  linksScene(
    r,
    'point 5: an answered question the computer has not read yet opens read only',
    (t) async {
      await show(t, [r.q.q(id, waiting: true)]);
      await tapIt(t);
      expect(find.text('Sent, not read yet'), findsOneWidget);
      expect(byK('admin-questions-back'), findsOneWidget);
      readOnly();
    },
  );

  linksScene(
    r,
    'point 5: an answer sent from this phone opens read only and shows the answer',
    (t) async {
      await show(t, [r.q.q(id, topic: 'chat', sub: 's1')]);
      await r.q.tapTab(t, 'Questions');
      await r.q.openRow(t, id);
      await r.q.pick(t, 'b');
      if (byK('admin-questions-back').evaluate().isNotEmpty) {
        await r.q.tapBack(t);
      }
      await r.tapKey(t, 'admin-send-sub-chat|s1');
      expect(r.q.repo.sent.where((m) => m.containsKey('answer')).length, 1);
      await r.q.tapTab(t, 'Talk');
      if (byK('admin-msg-m1').evaluate().isEmpty) {
        await r.tapKey(t, 'admin-conv-tile-c1');
      }
      await tapIt(t);
      expect(find.text('text $id'), findsOneWidget);
      expect(find.text('Your answer'), findsOneWidget);
      expect(find.text('b'), findsOneWidget);
      readOnly();
      expect(r.q.repo.sent.where((m) => m.containsKey('answer')).length, 1);
    },
  );

  linksScene(
    r,
    'point 5: while a number is in both lists the open question wins',
    (t) async {
      await show(t, [r.q.q(id), decided(id, answer: 'old answer')]);
      await tapIt(t);
      expect(byK('admin-question-choice-$id-0'), findsOneWidget);
      expect(find.text('old answer'), findsNothing);
    },
  );

  linksScene(
    r,
    'point 5: while a number is in both lists the waiting question wins over the decided one',
    (t) async {
      await show(t, [
        r.q.q(id, waiting: true),
        decided(id, answer: 'old answer'),
      ]);
      await tapIt(t);
      expect(find.text('Sent, not read yet'), findsOneWidget);
      expect(find.text('old answer'), findsNothing);
    },
  );

  linksScene(
    r,
    'point 3: a decided question that is removed becomes plain text again',
    (t) async {
      await show(t, [decided(id)]);
      expect(linksOnScreen(t), [id]);
      await r.change(t, items: [gone('d:$id', 'decided')]);
      expect(linksOnScreen(t), isEmpty);
      expect(
        find.textContaining(shownId('Decide $id'), findRichText: true),
        findsOneWidget,
      );
    },
  );

  linksScene(
    r,
    'point 5: tapping everywhere on the read-only page changes nothing',
    (t) async {
      await show(t, [decided(id, answer: 'yes please', conv: 'c1')]);
      await tapIt(t);
      await t.tap(find.text('yes please'), warnIfMissed: false);
      await t.tap(find.text('text $id'), warnIfMissed: false);
      await t.longPress(find.text('yes please'));
      await r.go(t);
      expect(find.text('yes please'), findsOneWidget);
      readOnly();
      expect(r.q.repo.sent, isEmpty);
      expect(r.q.spy.saved, isEmpty);
    },
  );
}

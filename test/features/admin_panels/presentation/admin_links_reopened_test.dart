import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';

/// A question that changes on the computer while its page is open.
void main() {
  final r = LinksRig();
  setUp(r.setUp);

  Future<void> openPage(WidgetTester t, AdminItem question) async {
    r.load([convOf('c1'), says('c1', 'm1', 'Decide $id'), question]);
    await r.open(t);
    await r.talk(t, 'c1');
    await r.type(t, 'half typed');
    await r.tapLink(t, id, within: 'admin-msg-m1');
    expect(
      find.text('text $id'),
      findsOneWidget,
      reason: 'setup: the question is shown',
    );
  }

  Future<void> backToTalk(WidgetTester t) async {
    await r.back(t);
    expect(byK('admin-msg-m1'), findsOneWidget);
    expect(byK('admin-questions-back'), findsNothing);
    expect(r.box(t), 'half typed');
  }

  final readOnly =
      <
        String,
        ({AdminItem Function() before, List<AdminItem> Function() after})
      >{
        'answered, not read yet': (
          before: () => r.q.q(id, conv: 'c1', waiting: true),
          after: () => [r.q.q(id, conv: 'c1', seq: 20)],
        ),
        'decided': (
          before: () => decided(id, conv: 'c1'),
          after: () => [
            gone('d:$id', 'decided', seq: 20),
            r.q.q(id, conv: 'c1', seq: 21),
          ],
        ),
      };
  for (final MapEntry(key: name, value: c) in readOnly.entries) {
    linksScene(
      r,
      'F1: the $name page is open and the answer is sent back: it becomes the normal question page',
      (t) async {
        await openPage(t, c.before());
        expect(
          byK('admin-question-choice-$id-0'),
          findsNothing,
          reason: 'setup: read only',
        );
        await r.change(t, items: c.after());
        expect(
          find.text('text $id'),
          findsOneWidget,
          reason: 'the page is not empty',
        );
        expect(
          byK('admin-question-choice-$id-0'),
          findsOneWidget,
          reason: 'it can be answered',
        );
        await r.q.pick(t, 'b');
        expect(
          r.q.spy.saved.toString(),
          contains(id),
          reason: 'the new answer is kept',
        );
        expect(byK('admin-questions-back'), findsOneWidget);
        await backToTalk(t);
      },
    );
  }

  linksScene(
    r,
    'F1: the open question page is on screen and the question is decided on the computer: it turns read only',
    (t) async {
      await openPage(t, r.q.q(id, conv: 'c1'));
      await r.tapKey(t, 'admin-question-choice-$id-other');
      await t.enterText(byK('admin-question-text-$id'), 'half an answer');
      await t.pump(const Duration(seconds: 1));
      await r.change(
        t,
        items: [
          gone('q:$id', 'question', seq: 20),
          decided(id, answer: 'take the blue one', conv: 'c1', seq: 21),
        ],
      );
      expect(
        find.text('text $id'),
        findsOneWidget,
        reason: 'the page is not empty',
      );
      expect(byK('admin-decided-answer'), findsOneWidget);
      expect(find.text('take the blue one'), findsOneWidget);
      expect(
        byK('admin-question-choice-$id-0'),
        findsNothing,
        reason: 'read only',
      );
      expect(
        r.q.repo.sent.where((m) => m.containsKey('answer')),
        isEmpty,
        reason: 'the half answer is not sent',
      );
      await backToTalk(t);
    },
  );

  linksScene(
    r,
    'F1: the open question page is on screen and the question is closed without an answer: it says so',
    (t) async {
      await openPage(t, r.q.q(id, conv: 'c1'));
      await r.change(
        t,
        items: [
          gone('q:$id', 'question', seq: 20),
          decided(id, state: 'closed', conv: 'c1', seq: 21),
        ],
      );
      expect(
        find.text('text $id'),
        findsOneWidget,
        reason: 'the page is not empty',
      );
      expect(byK('admin-decided-closed'), findsOneWidget);
      expect(byK('admin-question-choice-$id-0'), findsNothing);
      await backToTalk(t);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_reading.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import 'admin_talk_sending_line_test.dart' show clock;

void main() {
  final r = LinksRig();
  final p = LinksReading(r);
  setUp(r.setUp);

  /// The message stands in the chat at once, with the small clock
  /// (Q-M-00695, m-2737); the computer's row takes its place. Both above the box.
  Future<void> sentIsSeen(WidgetTester t) async {
    final sending = clock.hitTestable();
    final aid = r.q.repo.sent.lastWhere(
      (m) => m['kind'] == 'talk',
    )['answer_id'];
    expect(sending, findsOneWidget);
    expect(t.getRect(sending).bottom, lessThanOrEqualTo(p.boxTop(t)));
    expect(r.box(t), isEmpty);
    expect(r.sentKinds, contains('talk'));
    await r.change(
      t,
      items: [
        says(
          'c1',
          'o1',
          'my new words',
          from: 'owner',
          at: 9000,
          seq: 9000,
          aid: aid,
        ),
      ],
    );
    expect(clock, findsNothing, reason: 'the computer has it');
    expect(p.wholly(t, '$aid'), isTrue, reason: 'my message is in view');
    expect(p.ids(t).last, '$aid');
  }

  linksScene(
    r,
    'opened from a question and scrolled far up: a new message does not move what I read, and scrolling down reaches it',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 60));
      await p.fromQuestion(t);
      await p.drag(t, 300);
      await p.drag(t, 300);
      await p.drag(t, 300);
      final before = p.ids(t);
      final middle = before[before.length ~/ 2];
      final y = p.topOf(t, middle)!;
      expect(p.ids(t), containsAllInOrder(before));
      expect(p.ids(t), isNot(contains('m60')));
      await p.arrives(t, 'n1');
      expect(p.topOf(t, middle), closeTo(y, 0.5));
      expect(p.ids(t), before);
      expect(p.ids(t), isNot(contains('n1')));
      await p.arrives(t, 'n2');
      expect(p.topOf(t, middle), closeTo(y, 0.5));
      expect(p.ids(t), before);
      expect(p.ids(t), isNot(contains('n2')));
      await p.dragTo(t, 'n2', -400);
      expect(p.ids(t), containsAllInOrder(['n1', 'n2']));
    },
  );

  linksScene(
    r,
    'opened from a question that is the newest message: new messages are seen without scrolling',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 99));
      await p.fromQuestion(t);
      expect(p.wholly(t, 'm99'), isTrue);
      for (final n in ['n1', 'n2', 'n3']) {
        await p.arrives(t, n);
        expect(p.wholly(t, n), isTrue);
        expect(p.ids(t).last, n);
      }
    },
  );

  linksScene(
    r,
    'opened at an old question and scrolled down to the end: a new message is seen without scrolling',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 20));
      await p.fromQuestion(t);
      await p.dragTo(t, 'm99', -400);
      await p.drag(t, -400);
      await p.arrives(t, 'n1');
      expect(p.wholly(t, 'n1'), isTrue);
      expect(p.ids(t).last, 'n1');
    },
  );

  linksScene(
    r,
    'opened from the Talk list it starts at the end and new messages are seen',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 20));
      await p.fromList(t);
      expect(p.ids(t).last, 'm99');
      expect(p.wholly(t, 'm99'), isTrue);
      expect(byK('admin-anchor-m20'), findsNothing);
      await p.arrives(t, 'n1');
      expect(p.wholly(t, 'n1'), isTrue);
      expect(p.ids(t).last, 'n1');
    },
  );

  linksScene(
    r,
    'opened from the Talk list and scrolled up: a new message is reached by scrolling down',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 20));
      await p.fromList(t);
      await p.drag(t, 300);
      await p.drag(t, 300);
      await p.drag(t, 300);
      expect(p.ids(t), isNot(contains('m99')));
      await p.arrives(t, 'n1');
      expect(p.ids(t), isNot(contains('n1')));
      await p.dragTo(t, 'n1', -400);
      expect(p.ids(t).last, 'n1');
    },
  );

  for (final (name, at) in [
    ('the oldest', 0),
    ('one in the middle', 50),
    ('the newest', 99),
  ]) {
    linksScene(
      r,
      'I send a message from a conversation opened at a question that is $name: it is visible at once above the box',
      semantics: false,
      (t) async {
        p.load(p.messages(100, at: at));
        await p.fromQuestion(t);
        await r.type(t, 'my new words');
        await r.tapKey(t, 'admin-talk-send');
        await sentIsSeen(t);
      },
    );
  }

  linksScene(
    r,
    'opened from the Talk list, a message I send is visible above the box',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 20));
      await p.fromList(t);
      await r.type(t, 'my new words');
      await r.tapKey(t, 'admin-talk-send');
      await sentIsSeen(t);
    },
  );

  linksScene(
    r,
    'opened from a question that is the newest message and scrolled up: no new message moves what I read, not even the first',
    semantics: false,
    (t) async {
      p.load(p.messages(100, at: 99));
      await p.fromQuestion(t);
      for (var i = 0; i < 3; i++) {
        await p.drag(t, 300);
      }
      final before = p.ids(t);
      final middle = before[before.length ~/ 2];
      final y = p.topOf(t, middle)!;
      expect(before, isNot(contains('m99')), reason: 'setup: scrolled up');
      for (final n in ['n1', 'n2', 'n3']) {
        await p.arrives(t, n);
        expect(p.topOf(t, middle), closeTo(y, 0.5));
      }
    },
  );
}

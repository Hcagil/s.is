import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';

String number(int n) => 'Q-M-${n.toString().padLeft(5, '0')}';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  int built() => find
      .byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('admin-msg-'),
        skipOffstage: false,
      )
      .evaluate()
      .length;

  Future<void> manyMessages(WidgetTester t) async {
    r.load([
      convOf('c1'),
      convOf('c2'),
      for (var i = 1; i <= 200; i++) decided(number(i), conv: 'c1', seq: i),
      for (var i = 0; i < 1000; i++)
        says(
          'c1',
          'm$i',
          i == 3
              ? 'Please decide ${number(7)}'
              : 'line $i about ${number(1 + i % 200)}',
          at: 1000 + i,
          seq: 300 + i,
        ),
      says('c2', 'n1', 'See ${number(7)}'),
    ]);
    await r.open(t);
  }

  linksScene(
    r,
    'opened from the Talk list, of 1000 messages only those near the screen are built',
    semantics: false,
    (t) async {
      await manyMessages(t);
      await r.talk(t, 'c1');
      expect(
        built(),
        inInclusiveRange(5, 80),
        reason: 'opened from the Talk list',
      );
      expect(linksOnScreen(t), isNotEmpty);
    },
  );

  linksScene(
    r,
    'opened from a question, of 1000 messages only those near the screen are built',
    semantics: false,
    (t) async {
      await manyMessages(t);
      await r.talk(t, 'c2');
      await r.tapLink(t, number(7), within: 'admin-msg-n1');
      await r.tapKey(t, 'admin-question-conv-${number(7)}');
      expect(
        find.textContaining('Please decide', findRichText: true).hitTestable(),
        findsOneWidget,
        reason: 'the asking message is on screen',
      );
      expect(
        built(),
        inInclusiveRange(5, 120),
        reason: 'opened at an old message',
      );
    },
  );

  final pages = <String, AdminItem Function()>{
    'the open question': () => r.q.q(
      id,
      conv: 'c1',
      question: 'A long question about the colour of the button? ' * 6,
      answers: ['The first answer with many words in it', 'b'],
    ),
    'the decided question': () => decided(
      id,
      conv: 'c1',
      question: 'A long question about the colour of the button? ' * 6,
      answer: 'Take the blue one because it is easier to read. ' * 10,
    ),
  };
  for (final MapEntry(key: name, value: make) in pages.entries) {
    linksScene(r, 'the largest text at 320 wide fits on the page of $name', (
      t,
    ) async {
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      r.load([
        convOf('c1', topic: 'A conversation with a rather long name'),
        says('c1', 'm1', id),
        make(),
      ]);
      await r.open(t, size: const Size(320, 640));
      await r.talk(t, 'c1');
      await r.tapLink(t, id, within: 'admin-msg-m1');
      t.platformDispatcher.textScaleFactorTestValue = 2;
      await r.go(t);
      expect(t.takeException(), isNull);
      expect(byK('admin-questions-back'), findsOneWidget);
      expect(byK('admin-question-conv-$id'), findsOneWidget);
      final page = find.byType(Scrollable).hitTestable().first;
      for (var i = 0; i < 10; i++) {
        await t.drag(page, const Offset(0, -300));
        await r.go(t, 2);
        expect(t.takeException(), isNull);
      }
    });
  }

  for (final lang in ['en', 'tr']) {
    linksScene(r, 'the texts of the read-only page on a phone in $lang', (
      t,
    ) async {
      r.load([
        convOf('c1', topic: 'Colours'),
        says('c1', 'm1', 'See ${number(1)} and ${number(2)}'),
        decided(number(1), answer: 'blue', conv: 'c1'),
        decided(number(2), state: 'closed', conv: 'c1'),
      ]);
      await r.openIn(t, Locale(lang), 'c1');
      await r.tapLink(t, number(1), within: 'admin-msg-m1');
      expect(find.text('Your answer'), findsOneWidget);
      expect(find.text('Closed without an answer'), findsNothing);
      await r.back(t);
      await r.tapLink(t, number(2), within: 'admin-msg-m1');
      expect(find.text('Closed without an answer'), findsOneWidget);
      expect(find.text('Your answer'), findsNothing);
    });
  }

  test('the new texts are the approved ones', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final tr = lookupAppLocalizations(const Locale('tr'));
    expect(en.adminQuestionYourAnswer, 'Your answer');
    expect(tr.adminQuestionYourAnswer, 'Yanıtınız');
    expect(en.adminQuestionClosedNoAnswer, 'Closed without an answer');
    expect(tr.adminQuestionClosedNoAnswer, 'Yanıtlanmadan kapatıldı');
  });
}

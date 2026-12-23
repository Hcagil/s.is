import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  Future<void> swipeLeft(WidgetTester tester) async {
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();
  }

  const back = 'Swipe right to go back and change an answer.';
  const ticks = [
    Icons.check_circle_outline_rounded,
    Icons.check_circle_rounded,
    Icons.check_circle_outline,
    Icons.check_circle,
    Icons.check_rounded,
    Icons.check,
    Icons.done_rounded,
    Icons.done,
    Icons.done_all_rounded,
    Icons.done_all,
    Icons.task_alt_rounded,
    Icons.task_alt,
  ];
  final tick = find.byWidgetPredicate(
    (w) => w is Icon && ticks.contains(w.icon),
  );

  Future<void> start(
    WidgetTester t,
    int n, {
    Locale locale = const Locale('en'),
  }) async {
    rig.load([
      for (var i = 1; i <= n; i++)
        rig.q('Q-$i', topic: 'chat', sub: 's$i', at: 10 - i),
    ]);
    await rig.open(t, size: const Size(412, 1600), locale: locale);
    await rig.openRow(t, 'Q-1');
  }

  Future<void> toEnd(WidgetTester t, int n, {int answered = 0}) async {
    for (var i = 0; i < n; i++) {
      if (i < answered) await rig.pick(t, 'a');
      await swipeLeft(t);
    }
    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
      reason: 'setup: the end page',
    );
  }

  Future<void> sendGroup(WidgetTester t, int i) async {
    final key = find.byKey(ValueKey('admin-end-send-chat|s$i'));
    expect(key, findsOneWidget, reason: 'setup: group $i can be sent');
    await t.tap(key);
    await t.pumpAndSettle();
    expect(
      rig.repo.sent.where((m) => m['id'] == 'Q-$i').toList().length,
      1,
      reason: 'setup: it left the phone',
    );
  }

  Future<void> confirm(WidgetTester t) async {
    final a = rig.container.read(adminPanelsProvider).answers.last;
    await rig.deliver(t, [okResult(a.epoch, a.upSeq)]);
  }

  void shows(String title, String line, {bool ticked = false}) {
    expect(find.text(title), findsOneWidget, reason: 'title');
    expect(find.text(line), findsOneWidget, reason: 'line');
    expect(
      tick,
      ticked ? findsOneWidget : findsNothing,
      reason: 'tick only when all is answered and sent',
    );
  }

  void notSent() {
    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
      reason: 'still on the end page',
    );
    for (final s in [
      'Answer sent',
      'All answers sent',
      '1 answer sent',
      '2 answers sent',
      'Nothing else to answer here.',
    ]) {
      expect(find.text(s), findsNothing, reason: 'not sent yet: $s');
    }
    expect(tick, findsNothing, reason: 'no tick before the computer confirmed');
  }

  rig.scene('a) nothing answered, 2 questions', (tester) async {
    await start(tester, 2);
    await toEnd(tester, 2);
    shows(
      '0 of 2 questions answered',
      'Nothing sent yet. Swipe right to go back and answer.',
    );
    expect(find.text(back), findsNothing);
    notSent();
  });

  rig.scene('a) nothing answered, 1 question', (tester) async {
    await start(tester, 1);
    await toEnd(tester, 1);
    shows(
      '0 of 1 question answered',
      'Nothing sent yet. Swipe right to go back and answer.',
    );
    notSent();
  });

  rig.scene('a) under a Turkish app the page is English too', (tester) async {
    await start(tester, 2, locale: const Locale('tr'));
    await toEnd(tester, 2);
    shows(
      '0 of 2 questions answered',
      'Nothing sent yet. Swipe right to go back and answer.',
    );
    notSent();
  });

  rig.scene('b) some answered, not sent', (tester) async {
    await start(tester, 3);
    await toEnd(tester, 3, answered: 1);
    shows('1 of 3 questions answered', back);
    expect(find.byKey(const ValueKey('admin-end-not-sent')), findsOneWidget);
    notSent();
  });

  rig.scene('b) all 2 answered, not sent', (tester) async {
    await start(tester, 2);
    await toEnd(tester, 2, answered: 2);
    shows('All 2 questions answered', back);
    notSent();
  });

  rig.scene('b) the only question answered, not sent', (tester) async {
    await start(tester, 1);
    await toEnd(tester, 1, answered: 1);
    shows('Question answered', back);
    notSent();
  });

  rig.scene('c) 1 answer sent, 1 still open', (tester) async {
    await start(tester, 2);
    await toEnd(tester, 2, answered: 1);
    await sendGroup(tester, 1);
    await confirm(tester);
    shows(
      '1 answer sent',
      '1 question is still open. Swipe right to go back and answer it.',
    );
    expect(find.text('All answers sent'), findsNothing);
  });

  rig.scene('c) 2 answers sent, 2 still open', (tester) async {
    await start(tester, 4);
    await toEnd(tester, 4, answered: 2);
    await sendGroup(tester, 1);
    await confirm(tester);
    await sendGroup(tester, 2);
    await confirm(tester);
    shows(
      '2 answers sent',
      '2 questions are still open. Swipe right to go back and answer them.',
    );
  });

  rig.scene('d) all 2 answers sent', (tester) async {
    await start(tester, 2);
    await toEnd(tester, 2, answered: 2);
    await sendGroup(tester, 1);
    await confirm(tester);
    await sendGroup(tester, 2);
    await confirm(tester);
    shows('All answers sent', 'Nothing else to answer here.', ticked: true);
    expect(find.textContaining('Swipe right'), findsNothing);
  });

  rig.scene('d) the only answer sent', (tester) async {
    await start(tester, 1);
    await toEnd(tester, 1, answered: 1);
    await sendGroup(tester, 1);
    await confirm(tester);
    shows('Answer sent', 'Nothing else to answer here.', ticked: true);
    expect(find.text('All answers sent'), findsNothing);
  });

  rig.scene('sending, others open: nothing says sent', (tester) async {
    await start(tester, 2);
    await toEnd(tester, 2, answered: 1);
    await sendGroup(tester, 1);
    notSent();
  });

  rig.scene('sending the last ones: nothing says sent on the end page', (
    tester,
  ) async {
    await start(tester, 2);
    await toEnd(tester, 2, answered: 2);
    await sendGroup(tester, 1);
    await confirm(tester);
    await sendGroup(tester, 2);
    expect(
      find.byKey(const ValueKey('admin-questions-all-title')),
      findsOneWidget,
      reason: 'still on the end page',
    );
    expect(find.text('All answers sent'), findsNothing);
    expect(tick, findsNothing);
  });

  rig.scene('the computer refuses the answer: nothing says sent', (
    tester,
  ) async {
    await start(tester, 2);
    await toEnd(tester, 2, answered: 1);
    await sendGroup(tester, 1);
    final a = rig.container.read(adminPanelsProvider).answers.last;
    await rig.deliver(tester, [
      failResult(a.epoch, a.upSeq, AdminAnswerCode.notOpen),
    ]);
    notSent();
  });

  rig.scene(
    'mixed: one sent, one saved, one open: the saved one counts first',
    (tester) async {
      await start(tester, 3);
      await toEnd(tester, 3, answered: 2);
      await sendGroup(tester, 1);
      await confirm(tester);
      expect(find.text(back), findsOneWidget);
      expect(find.byKey(ValueKey('admin-end-send-chat|s2')), findsOneWidget);
      notSent();
    },
  );

  test('the Turkish texts of the end page exist', () {
    final arb = File('lib/l10n/app_tr.arb').readAsStringSync();
    for (final re in [
      r'Henüz hiçbir şey gönderilmedi\. Geri dönüp yanıtlamak için sağa kaydırın\.',
      r'(\{\w+\}|#) yanıt gönderildi',
      r'(\{\w+\}|#) soru hâlâ yanıtsız\. Geri dönüp yanıtlamak için sağa kaydırın\.',
      r'Tüm yanıtlar gönderildi',
      r'Yanıt gönderildi',
      r'Burada yanıtlanacak başka soru yok\.',
    ]) {
      expect(RegExp(re).hasMatch(arb), isTrue, reason: re);
    }
  });
}

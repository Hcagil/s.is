import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('tapping an answer saves it and moves on after 300 ms', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap answer 'a'
    await tester.tap(find.text('a'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1 of 2'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('Send (1)'), findsOneWidget);
  });

  rig.scene('a written answer: Save saves and moves on', (tester) async {
    rig.load([
      rig.q('Q-1', kind: 'text', answers: const [], at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    final boxKey = const ValueKey('admin-question-text-Q-1');
    await tester.enterText(find.byKey(boxKey), 'hello');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('admin-question-save-Q-1')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.text('Send (1)'), findsOneWidget);
  });

  rig.scene('the newline key in the written box does not send or move on', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', kind: 'text', answers: const [], at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    final boxKey = const ValueKey('admin-question-text-Q-1');
    await tester.showKeyboard(find.byKey(boxKey));
    tester.testTextInput.enterText('hello');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.pump();

    expect(rig.repo.sent.isEmpty, isTrue);
    expect(find.text('1 of 2'), findsOneWidget);
    final tf = tester.widget<TextField>(find.byKey(boxKey));
    expect(tf.controller!.text, equals('hello'));
    // the key inserts a line break: it must not be a "done" key with a handler
    expect(tf.textInputAction, TextInputAction.newline);
    expect(tf.onSubmitted, isNull);
  });

  rig.scene('swiping back shows the saved written text and it can be changed', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', kind: 'text', answers: const [], at: 2)]);
    await rig.open(tester);

    // open Q-1 page and save
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();
    final boxKey = const ValueKey('admin-question-text-Q-1');
    await tester.enterText(find.byKey(boxKey), 'hello');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('admin-question-save-Q-1')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // swipe back
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.text('hello'), findsOneWidget);

    // change text and save
    await tester.enterText(find.byKey(boxKey), 'hello2');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('admin-question-save-Q-1')));
    await tester.pumpAndSettle();

    // back to the page, then send
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['answer'], equals('hello2'));
    expect(rig.repo.sent.single['id'], equals('Q-1'));
  });

  rig.scene('swiping back after a choice keeps it and it can be changed', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 2)]);
    await rig.open(tester);

    // open Q-1 page and tap 'a'
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();

    // swipe back
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();

    // tap 'b'
    await tester.tap(find.text('b'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // back to the page, then send
    await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.single['answer'], equals('b'));
    expect(rig.repo.sent.single['id'], equals('Q-1'));
  });

  rig.scene(
    'a written answer counts in Send only after Save, editing un-saves',
    (tester) async {
      rig.load([rig.q('Q-1', kind: 'text', answers: const [], at: 1)]);
      await rig.open(tester);

      // open Q-1 page
      await tester.tap(find.text('text Q-1'));
      await tester.pumpAndSettle();

      final boxKey = const ValueKey('admin-question-text-Q-1');
      await tester.enterText(find.byKey(boxKey), 'hello');
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Send'), findsOneWidget);
      expect(find.text('Send (1)'), findsNothing);

      // save
      await tester.tap(find.byKey(const ValueKey('admin-question-save-Q-1')));
      await tester.pumpAndSettle();

      // swipe back from the last page
      await tester.fling(find.byType(PageView), const Offset(400, 0), 1000);
      await tester.pumpAndSettle();

      expect(find.text('1 of 1'), findsOneWidget);
      expect(find.text('Send (1)'), findsOneWidget);

      // edit again
      await tester.enterText(find.byKey(boxKey), 'hello!');
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Send (1)'), findsNothing);
      expect(find.text('Send'), findsOneWidget);
    },
  );

  rig.scene('a restored draft is not counted as saved', (tester) async {
    rig.setUp(drafts: {'q:Q-1': 'old words'});
    rig.load([rig.q('Q-1', kind: 'text', answers: const [], at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    expect(find.text('old words'), findsOneWidget);
    expect(find.text('Send (1)'), findsNothing);
  });
}

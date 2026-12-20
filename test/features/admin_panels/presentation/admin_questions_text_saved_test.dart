import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  const boxKey = ValueKey('admin-question-text-Q-1');
  const saveKey = ValueKey('admin-question-save-Q-1');
  const cardKey = ValueKey('admin-question-text-card-Q-1');

  Future<void> openAndSave(WidgetTester tester, String text) async {
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(boxKey), text);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(saveKey));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  rig.scene('a saved written answer shows in its card and can be changed', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', kind: 'text', answers: const [], at: 2)]);
    await rig.open(tester);
    await openAndSave(tester, 'hello');

    expect(find.text('1 of 1'), findsOneWidget);
    expect(find.byKey(boxKey), findsNothing);
    expect(find.byKey(saveKey), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(cardKey),
        matching: find.byKey(const ValueKey('admin-question-text-saved-Q-1')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(cardKey), matching: find.text('hello')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(cardKey));
    await tester.pumpAndSettle();
    expect(find.byKey(saveKey), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(boxKey), matching: find.text('hello')),
      findsOneWidget,
    );

    await tester.enterText(find.byKey(boxKey), 'hello2');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(saveKey));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['answer'], equals('hello2'));
    expect(rig.repo.sent.single['id'], equals('Q-1'));
  });

  rig.scene('a written answer counts only after Save, editing un-saves', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', kind: 'text', answers: const [], at: 1)]);
    await rig.open(tester);
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(boxKey), 'hello');
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Send'), findsOneWidget);
    expect(find.text('Send (1)'), findsNothing);

    await tester.tap(find.byKey(saveKey));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Send (1)'), findsOneWidget);

    await tester.tap(find.byKey(cardKey));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(boxKey), 'hello!');
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Send (1)'), findsNothing);
    expect(find.text('Send'), findsOneWidget);
  });
}

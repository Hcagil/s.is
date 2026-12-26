import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(rig.setUp);

  // Helper to load a fresh list with a new question arriving.
  Future<void> arrive(WidgetTester t) async {
    final first = rig.q(
      'Q-3',
      topic: 'chat',
      sub: 's3',
      at: 1,
      kind: 'text',
      answers: const [],
    );
    rig.loadFresh([first, rig.q('Q-9', topic: 'chat', sub: 's9', at: 9)]);
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await t.pumpAndSettle();
  }

  rig.scene('A new question while he types: his page and his words stay', (
    tester,
  ) async {
    final first = rig.q(
      'Q-3',
      topic: 'chat',
      sub: 's3',
      at: 1,
      kind: 'text',
      answers: const [],
    );
    rig.load([first]);
    await rig.open(tester, size: size);
    await rig.openRow(tester, 'Q-3');

    final box = find.byKey(const ValueKey('admin-question-text-Q-3'));
    await tester.enterText(box, 'half a thought');
    await tester.pump(const Duration(milliseconds: 100));
    await arrive(tester);

    expect(box, findsOneWidget);
    expect(
      find.descendant(of: box, matching: find.text('half a thought')),
      findsOneWidget,
    );
    expect(find.text('text Q-9'), findsNothing);

    await rig.tapBack(tester);
    expect(find.text('text Q-9'), findsOneWidget);

    await rig.openRow(tester, 'Q-3');
    expect(
      find.descendant(of: box, matching: find.text('half a thought')),
      findsOneWidget,
    );
    expect(rig.repo.sent.any((m) => m.containsKey('answer')), isFalse);
  });

  rig.scene('The keyboard focus stays when a new question arrives', (
    tester,
  ) async {
    final first = rig.q(
      'Q-3',
      topic: 'chat',
      sub: 's3',
      at: 1,
      kind: 'text',
      answers: const [],
    );
    rig.load([first]);
    await rig.open(tester, size: size);
    await rig.openRow(tester, 'Q-3');

    final box = find.byKey(const ValueKey('admin-question-text-Q-3'));
    await tester.tap(box);
    await tester.pumpAndSettle();
    await tester.enterText(box, 'half');
    await tester.pumpAndSettle();

    await arrive(tester);

    expect(tester.testTextInput.hasAnyClients, isTrue);
    final editable = tester.widget<EditableText>(
      find.descendant(of: box, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);
  });
}

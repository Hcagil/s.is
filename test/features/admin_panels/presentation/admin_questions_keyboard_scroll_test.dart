import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene(
    'long question with the keyboard up: text and options scroll as one, Save stays above the keyboard',
    (tester) async {
      final question = List.generate(
        40,
        (i) => 'Paragraph $i words',
      ).join('\n\n');

      rig.load([
        rig.q('Q-1', at: 1, question: question, answers: ['a', 'b', 'c', 'd']),
      ]);

      await rig.open(tester, size: const Size(360, 640));

      // Simulate keyboard up
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();

      // Tap the first paragraph to focus the text field
      await tester.tap(find.textContaining('Paragraph 0'));
      await tester.pumpAndSettle();

      // Ensure the "Other" button is visible before tapping
      await tester.ensureVisible(find.textContaining('Other'));
      await tester.pumpAndSettle();

      // Tap the "Other" button to open the write box
      await tester.tap(find.textContaining('Other'));
      await tester.pumpAndSettle();

      final beforeA = tester.getTopLeft(find.text('a')).dy;
      final beforeText = tester
          .getTopLeft(find.textContaining('Paragraph 0').first)
          .dy;

      // Drag the question text up
      await tester.dragFrom(const Offset(180, 120), const Offset(0, -150));
      await tester.pumpAndSettle();

      // Verify answer button has moved up (scrolled with text)
      expect(tester.getTopLeft(find.text('a')).dy, lessThan(beforeA));

      // Verify the paragraph text has scrolled up or disappeared
      final after = find.textContaining('Paragraph 0');
      expect(
        after.evaluate().isEmpty ||
            tester.getTopLeft(after.first).dy < beforeText,
        isTrue,
      );

      // Verify the reading area viewport is not tiny
      final viewportHeight = tester
          .getSize(find.byType(SingleChildScrollView).first)
          .height;
      expect(viewportHeight, greaterThan(100));

      // Verify the Save button is pinned above the keyboard
      final saveKey = const ValueKey('admin-question-save-Q-1');
      expect(find.byKey(saveKey), findsOneWidget);
      final beforeSaveDy = tester.getBottomLeft(find.byKey(saveKey)).dy;
      expect(beforeSaveDy, lessThanOrEqualTo(640 - 280));

      // Drag again to ensure Save stays pinned
      await tester.dragFrom(const Offset(180, 120), const Offset(0, -150));
      await tester.pumpAndSettle();

      final afterSaveDy = tester.getBottomLeft(find.byKey(saveKey)).dy;
      expect(afterSaveDy, lessThanOrEqualTo(640 - 280));
      expect(afterSaveDy, equals(beforeSaveDy));
    },
  );
}

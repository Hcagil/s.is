import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene(
    'long question with the keyboard up: the text scrolls, the answer buttons stay',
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

      // Verify answer button stays in place
      expect(tester.getTopLeft(find.text('a')).dy, equals(beforeA));

      // Verify the paragraph text has scrolled up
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
    },
  );
}

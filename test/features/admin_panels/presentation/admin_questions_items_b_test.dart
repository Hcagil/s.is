import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // item 6: the count leaves waiting questions out
  rig.scene('item 6: the count leaves waiting questions out', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 3),
      rig.q('Q-2', topic: 'chat', sub: 'a', waiting: true, at: 2),
      rig.q('Q-3', topic: 'chat', sub: 'a', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    // The chat group for answer 'a' should show "2 to answer"
    final chatGroup = find.descendant(
      of: find.byKey(const ValueKey('admin-question-group-chat|a')),
      matching: find.text('2 to answer'),
    );
    expect(chatGroup, findsOneWidget);
  });

  // item 7: the row text shows at most 3 lines, the rest is cut
  rig.scene('item 7: the row text shows at most 3 lines, the rest is cut', (
    tester,
  ) async {
    final longText = List.filled(80, 'word').join(' ');
    rig.load([rig.q('Q-1', question: longText)]);
    await rig.open(tester, size: const Size(412, 2000));

    final textFinder = find.textContaining('word word').first;
    final paragraph = tester.renderObject<RenderParagraph>(textFinder);
    final style = paragraph.text.style!;
    expect(paragraph.maxLines, 3);
    expect(paragraph.didExceedMaxLines, isTrue);
    expect(
      tester.getSize(textFinder).height,
      closeTo(3 * style.fontSize! * style.height!, 1),
    );
  });

  // item 8: From link opens the conversation, none without conv
  rig.scene('item 8: From link opens the conversation', (tester) async {
    // Scene A: with conversation
    rig.load([rig.q('Q-1', conv: 'c1', at: 2), rig.convItem('c1')]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(find.text('From c1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admin-question-conv-Q-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
  });

  rig.scene('item 8: no From link without a conversation', (tester) async {
    rig.load([rig.q('Q-1', at: 2)]);
    await rig.open(tester, size: const Size(412, 2000));
    expect(find.textContaining('From '), findsNothing);
  });

  // item 9: a row opens its page and back returns to the list
  rig.scene('item 9: a row opens its page and back returns to the list', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester, size: const Size(412, 2000));

    await rig.openRow(tester, 'Q-1');
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsNothing);

    await rig.tapBack(tester);
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.text('text Q-1'), findsOneWidget);
  });

  // item 10: a waiting row is muted, says so and does nothing
  rig.scene('item 10: a waiting row is muted, says so and does nothing', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', waiting: true, at: 1)]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(find.text('Sent, not read yet'), findsOneWidget);
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });
}

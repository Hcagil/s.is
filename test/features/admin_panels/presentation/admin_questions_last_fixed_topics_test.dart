import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../support/admin_questions_rig.dart';
import 'package:flutter/rendering.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene(
      'after the last answer the All answered page shows',
      (tester) async {
    rig.load([rig.q('Q-1', at: 2)]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap answer 'a'
    await tester.tap(find.text('a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-questions-all-title')),
        findsOneWidget);
    expect(find.text('Swipe right to go back and change an answer.'),
        findsOneWidget);
    expect(find.text('Send (1)'), findsOneWidget);
  });

  rig.scene(
      'the All answered page is not there while a question is open',
      (tester) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap answer 'a'
    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-questions-all-title')),
        findsNothing);

    // swipe next
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-questions-all-title')),
        findsNothing);
  });

  rig.scene(
      'pages stay fixed while swiping, a new question shows on return',
      (tester) async {
    rig.load([rig.q('Q-1', at: 2), rig.q('Q-2', at: 1)]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // deliver new question Q-3
    await rig.deliver(tester, const [], items: [rig.q('Q-3', at: 3)]);

    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('3 of 3'), findsNothing);

    // swipe next
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('2 of 2'), findsOneWidget);

    // tap back key
    await tester.tap(find.byKey(const ValueKey('admin-questions-back')));
    await tester.pumpAndSettle();

    expect(find.text('text Q-3'), findsOneWidget);
  });

  rig.scene('topics are open by default', (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester);

    expect(find.text('text Q-1'), findsOneWidget);
  });

  rig.scene('topic title is bigger than the sub title and the sub is grey',
      (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester);

    final topicStyle = tester
        .renderObject<RenderParagraph>(find.text('chat'))
        .text
        .style!;
    final subStyle = tester
        .renderObject<RenderParagraph>(find.text('s1'))
        .text
        .style!;

    expect(topicStyle.fontSize, greaterThan(subStyle.fontSize!));
    expect(topicStyle.color, isNot(equals(subStyle.color)));
  });

  rig.scene('a topic can be closed and opened', (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester);

    // close
    await tester.tap(find.text('chat'));
    await tester.pumpAndSettle();
    expect(find.text('text Q-1'), findsNothing);

    // open again
    await tester.tap(find.text('chat'));
    await tester.pumpAndSettle();
    expect(find.text('text Q-1'), findsOneWidget);
  });
}

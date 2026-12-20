import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. one title per sub
  rig.scene('one title per sub', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-4', topic: 'tools', at: 4),
      rig.q('Q-6', topic: 'tools', at: 3),
      rig.q('Q-7', topic: 'tools', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(
      find.byKey(const ValueKey('admin-question-group-chat|a')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-group-chat|b')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-group-tools|')),
      findsOneWidget,
    );

    expect(find.text('Chat · a'), findsOneWidget);
    expect(find.text('Chat · b'), findsOneWidget);
    expect(find.text('Tools'), findsOneWidget);
  });

  // 2. no topic header and no fold arrow
  rig.scene('no topic header, no fold arrow, a chevron on every row', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-4', topic: 'tools', at: 4),
      rig.q('Q-6', topic: 'tools', at: 3),
      rig.q('Q-7', topic: 'tools', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(
      find.byKey(const ValueKey('admin-question-topic-chat')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('admin-question-topic-tools')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('admin-question-sub-chat|a')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('admin-question-sub-chat|b')),
      findsNothing,
    );

    expect(find.byIcon(Icons.chevron_right), findsNWidgets(7));
    expect(find.byIcon(Icons.expand_more), findsNothing);
    expect(find.byIcon(Icons.expand_less), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
  });

  // 3. one count per title
  rig.scene('one count per title', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-4', topic: 'tools', at: 4),
      rig.q('Q-6', topic: 'tools', at: 3),
      rig.q('Q-7', topic: 'tools', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-group-chat|a')),
        matching: find.text('1 to answer'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-group-chat|b')),
        matching: find.text('2 to answer'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-group-tools|')),
        matching: find.text('4 to answer'),
      ),
      findsOneWidget,
    );
  });

  // 4. rows show only the text
  rig.scene('rows show only the text', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-4', topic: 'tools', at: 4),
      rig.q('Q-6', topic: 'tools', at: 3),
      rig.q('Q-7', topic: 'tools', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    for (var id in ['Q-1', 'Q-2', 'Q-3', 'Q-4', 'Q-5', 'Q-6', 'Q-7']) {
      expect(find.text('text $id'), findsOneWidget);
    }
    expect(find.text('Q-1'), findsNothing);
    expect(find.text('Q-3'), findsNothing);
  });

  // 5. tapping a title does not hide its questions
  rig.scene('tapping a title does not hide its questions', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    await tester.tap(find.byKey(const ValueKey('admin-question-group-chat|b')));
    await tester.pumpAndSettle();

    expect(find.text('text Q-2'), findsOneWidget);
    expect(find.text('text Q-5'), findsOneWidget);
    expect(find.text('text Q-1'), findsOneWidget);
  });

  // 6. a title sits above its questions and its Send below them
  rig.scene('the Send sits in the title header, above the questions', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
      rig.q('Q-3', topic: 'tools', at: 5),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    final title = find.byKey(const ValueKey('admin-question-group-chat|b'));
    final send = find.byKey(const ValueKey('admin-send-sub-chat|b'));
    expect(find.descendant(of: title, matching: send), findsOneWidget);
    expect(
      tester.getTopLeft(title).dy < tester.getTopLeft(find.text('text Q-2')).dy,
      isTrue,
    );
    // no Send row under the questions: the Send is above the last question
    expect(
      tester.getTopLeft(send).dy < tester.getTopLeft(find.text('text Q-5')).dy,
      isTrue,
    );
  });

  rig.scene('a question without sub has its Send in the header', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-7', topic: 'tools', at: 2),
    ]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-question-group-tools|')),
        matching: find.byKey(const ValueKey('admin-send-topic-tools')),
      ),
      findsOneWidget,
    );
  });

  // 8. an unknown topic goes to Other
  rig.scene('an unknown topic goes to Other', (tester) async {
    rig.load([rig.q('Q-1', topic: 'nonsense', at: 1)]);
    await rig.open(tester, size: const Size(412, 2000));

    expect(find.text('Other'), findsOneWidget);
    expect(find.text('text Q-1'), findsOneWidget);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. everything is open by default
  rig.scene('everything is open by default', (tester) async {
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

    // topic headers
    expect(
      find.byKey(const ValueKey('admin-question-topic-chat')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-topic-tools')),
      findsOneWidget,
    );

    // sub headers
    expect(
      find.byKey(const ValueKey('admin-question-sub-chat|a')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-sub-chat|b')),
      findsOneWidget,
    );

    // all question texts
    for (var id in ['Q-1', 'Q-2', 'Q-3', 'Q-4', 'Q-5', 'Q-6', 'Q-7']) {
      expect(find.text('text $id'), findsOneWidget);
    }
  });

  // 2. tapping a topic closes and opens it
  rig.scene('tapping a topic closes and opens it', (tester) async {
    rig.load([
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-4', topic: 'tools', at: 4),
      rig.q('Q-6', topic: 'tools', at: 3),
      rig.q('Q-7', topic: 'tools', at: 2),
    ]);
    await rig.open(tester);

    final topicKey = const ValueKey('admin-question-topic-tools');
    await tester.tap(find.byKey(topicKey));
    await tester.pumpAndSettle();

    expect(find.text('text Q-3'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(topicKey),
        matching: find.text('4 to answer'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(topicKey));
    await tester.pumpAndSettle();

    expect(find.text('text Q-3'), findsOneWidget);
  });

  // 3. tapping a sub closes and opens only that sub
  rig.scene('tapping a sub closes and opens only that sub', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
    ]);
    await rig.open(tester);

    final subKey = const ValueKey('admin-question-sub-chat|b');
    await tester.tap(find.byKey(subKey));
    await tester.pumpAndSettle();

    expect(find.text('text Q-2'), findsNothing);
    expect(find.text('text Q-5'), findsNothing);
    expect(find.text('text Q-1'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(subKey),
        matching: find.text('2 to answer'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(subKey));
    await tester.pumpAndSettle();

    expect(find.text('text Q-2'), findsOneWidget);
  });

  // 4. closing a topic hides its subs questions
  rig.scene('closing a topic hides its subs questions', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
      rig.q('Q-2', topic: 'chat', sub: 'b', at: 7),
      rig.q('Q-5', topic: 'chat', sub: 'b', at: 6),
      rig.q('Q-3', topic: 'tools', at: 5),
    ]);
    await rig.open(tester);

    final topicKey = const ValueKey('admin-question-topic-chat');
    await tester.tap(find.byKey(topicKey));
    await tester.pumpAndSettle();

    expect(find.text('text Q-1'), findsNothing);
    expect(find.text('text Q-2'), findsNothing);
    expect(find.text('text Q-5'), findsNothing);
    expect(find.text('text Q-3'), findsOneWidget);
  });

  // 5. a question without sub sits directly under its topic
  rig.scene('a question without sub sits directly under its topic', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-3', topic: 'tools', at: 5),
      rig.q('Q-1', topic: 'chat', sub: 'a', at: 8),
    ]);
    await rig.open(tester);

    expect(
      find.byKey(const ValueKey('admin-question-sub-tools|')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('admin-question-sub-chat|')),
      findsNothing,
    );
  });

  // 6. an unknown topic goes to other
  rig.scene('an unknown topic goes to other', (tester) async {
    rig.load([rig.q('Q-1', topic: 'nonsense', at: 1)]);
    await rig.open(tester);

    expect(
      find.byKey(const ValueKey('admin-question-topic-other')),
      findsOneWidget,
    );
    expect(find.text('text Q-1'), findsOneWidget);
  });
}

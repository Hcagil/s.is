import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. the page top bar has back, position and Send
  rig.scene(
      'the page top bar has back, position and Send',
      (tester) async {
    rig.load([
      rig.q('Q-1', at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-position')), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-send')), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
  });

  // 2. back returns to the list
  rig.scene('back returns to the list', (tester) async {
    rig.load([
      rig.q('Q-1', at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap back
    await tester.tap(find.byKey(const ValueKey('admin-questions-back')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.text('text Q-1'), findsOneWidget);
    expect(find.text('text Q-2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
  });

  // 3. the list header shows Send (N)
  rig.scene('the list header shows Send (N)', (tester) async {
    rig.load([
      rig.q('Q-1', at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap answer 'a'
    await tester.tap(find.text('a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // go back to list
    await tester.tap(find.byKey(const ValueKey('admin-questions-back')));
    await tester.pumpAndSettle();

    expect(find.text('Send (1)'), findsOneWidget);
    expect(find.text('Newest first'), findsOneWidget);
  });

  // 4. Send from the list sends the saved answers
  rig.scene('Send from the list sends the saved answers', (tester) async {
    rig.load([
      rig.q('Q-1', at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap answer 'a'
    await tester.tap(find.text('a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // go back to list
    await tester.tap(find.byKey(const ValueKey('admin-questions-back')));
    await tester.pumpAndSettle();

    // tap Send on list
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['id'], equals('Q-1'));
    expect(rig.repo.sent.single['answer'], equals('a'));
  });

  // 5. Send with nothing saved sends nothing
  rig.scene('Send with nothing saved sends nothing', (tester) async {
    rig.load([
      rig.q('Q-1', at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // tap Send on list without selecting an answer
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.isEmpty, isTrue);
  });

  // 6. Send from a page sends and goes back to the list
  rig.scene('Send from a page sends and goes back to the list', (tester) async {
    rig.load([
      rig.q('Q-1', at: 2),
      rig.q('Q-2', at: 1),
    ]);
    await rig.open(tester);

    // open Q-1 page
    await tester.tap(find.text('text Q-1'));
    await tester.pumpAndSettle();

    // tap answer 'a'
    await tester.tap(find.text('a'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    // tap Send on page
    await tester.tap(find.byKey(const ValueKey('admin-send')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['id'], equals('Q-1'));
    expect(rig.repo.sent.single['answer'], equals('a'));

    // back to list
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-questions-back')), findsNothing);
  });
}

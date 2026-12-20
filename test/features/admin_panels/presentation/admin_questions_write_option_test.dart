import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. a write option opens the box and does not advance
  rig.scene('a write option opens the box and does not advance', (
    tester,
  ) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 2,
        answers: ['Change it (write what)', 'b'],
      ),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await tester.tap(find.text('Change it (write what)'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-save-Q-1')),
      findsOneWidget,
    );
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Write your answer'), findsOneWidget);
  });

  // 2. the typed text counts only after Save, sent as option: typed
  rig.scene('the typed text counts only after Save, sent as option: typed', (
    tester,
  ) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 2,
        answers: ['Change it (write what)', 'b'],
      ),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await tester.tap(find.text('Change it (write what)'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      '  blue  ',
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Send (1)'), findsNothing);
    await rig.writeAndSave(tester, 'Q-1', '  blue  ');

    expect(find.text('2 of 2'), findsOneWidget);
    await rig.tapBack(tester);
    expect(find.text('Send (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();

    expect(rig.repo.sent.length, 1);
    expect(rig.repo.sent.single['id'], equals('Q-1'));
    expect(
      rig.repo.sent.single['answer'],
      equals('Change it (write what): blue'),
    );
  });

  // 3. Save with an empty box does nothing
  rig.scene('Save with an empty box does nothing', (tester) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 2,
        answers: ['Change it (write what)', 'b'],
      ),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await tester.tap(find.text('Change it (write what)'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('admin-question-save-Q-1')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Send (1)'), findsNothing);
  });

  // 4. an option that does not ask to write advances with no box
  rig.scene('an option that does not ask to write advances with no box', (
    tester,
  ) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 2,
        answers: ['Overwrite it', 'b'],
      ),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await rig.pick(tester, 'Overwrite it');

    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-question-text-Q-1')), findsNothing);
  });

  // 5. the Other card opens the box with the same hint and sends only the typed text
  rig.scene(
    'the Other card opens the box with the same hint and sends only the typed text',
    (tester) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 2, answers: ['a', 'b']),
        rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
      ]);
      await rig.open(tester, size: const Size(412, 800));

      await rig.openRow(tester, 'Q-1');

      await tester.tap(find.textContaining('Other'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('admin-question-text-Q-1')),
        findsOneWidget,
      );
      expect(find.text('Write your answer'), findsOneWidget);

      await rig.writeAndSave(tester, 'Q-1', 'mine');

      await rig.tapBack(tester);
      await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
      await tester.pumpAndSettle();

      expect(rig.repo.sent.single['answer'], equals('mine'));
      expect(rig.repo.sent.single['id'], equals('Q-1'));
    },
  );

  // 6. a write option matches in any case
  rig.scene('a write option matches in any case', (tester) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 2,
        answers: ['WRITE it here', 'b'],
      ),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await tester.tap(find.text('WRITE it here'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      findsOneWidget,
    );
    expect(find.text('1 of 2'), findsOneWidget);
  });

  // 7. a plain option does not open the box
  rig.scene('a plain option does not open the box', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2, answers: ['Rewrite', 'b']),
      rig.q('Q-2', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await rig.pick(tester, 'Rewrite');

    expect(find.text('2 of 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-question-text-Q-1')), findsNothing);
  });

  rig.scene('a write option Save that completes the sub keeps the page', (
    tester,
  ) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 2,
        answers: ['Change it (write what)', 'b'],
      ),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');
    await tester.tap(find.text('Change it (write what)'));
    await tester.pumpAndSettle();
    await rig.writeAndSave(tester, 'Q-1', 'blue');
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Send (1)'), findsOneWidget);
    expect(rig.sendOn(tester, 'admin-send'), isTrue);
    expect(rig.sendLook(tester, 'admin-send'), equals('green'));
  });
}

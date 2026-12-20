import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // 1. no Save button with plain options
  rig.scene('no Save button with plain options', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    expect(find.byKey(const ValueKey('admin-question-save-Q-1')), findsNothing);
    expect(find.byKey(const ValueKey('admin-question-text-Q-1')), findsNothing);
  });

  // 2. Save shows only while the write box is open
  rig.scene('Save shows only while the write box is open', (tester) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    await tester.tap(find.textContaining('Other'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('admin-question-save-Q-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      findsOneWidget,
    );

    await rig.writeAndSave(tester, 'Q-1', 'blue');

    expect(find.byKey(const ValueKey('admin-question-save-Q-1')), findsNothing);
  });

  // 3. after Save the box collapses and the saved text shows under Other
  rig.scene(
    'after Save the box collapses and the saved text shows under Other',
    (tester) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
        rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
      ]);
      await rig.open(tester, size: const Size(412, 800));

      await rig.openRow(tester, 'Q-1');

      await tester.tap(find.textContaining('Other'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await rig.writeAndSave(tester, 'Q-1', 'blue');

      expect(
        find.byKey(const ValueKey('admin-question-text-Q-1')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('admin-question-save-Q-1')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('admin-question-other-saved-Q-1')),
          matching: find.textContaining('blue'),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      expect(find.text('1 of 2'), findsOneWidget);
    },
  );

  // 4. tapping Other again reopens the box with the saved text and un-saves
  rig.scene(
    'tapping Other again reopens the box with the saved text and un-saves',
    (tester) async {
      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 2),
        rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
      ]);
      await rig.open(tester, size: const Size(412, 800));

      await rig.openRow(tester, 'Q-1');

      await tester.tap(find.textContaining('Other'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await rig.writeAndSave(tester, 'Q-1', 'blue');

      await tester.tap(find.textContaining('Other'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('admin-question-text-Q-1')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('admin-question-text-Q-1')),
          matching: find.text('blue'),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('admin-question-other-saved-Q-1')),
        findsNothing,
      );

      await rig.tapBack(tester);
      expect(find.text('Send (1)'), findsNothing);
    },
  );

  // 5. a text question keeps its field and Save, no Other
  rig.scene('a text question keeps its field and Save, no Other', (
    tester,
  ) async {
    rig.load([
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 2, kind: 'text'),
      rig.q('Q-2', topic: 'chat', sub: 's2', at: 1),
    ]);
    await rig.open(tester, size: const Size(412, 800));

    await rig.openRow(tester, 'Q-1');

    expect(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-question-save-Q-1')),
      findsOneWidget,
    );
    expect(find.textContaining('Other'), findsNothing);
  });
}

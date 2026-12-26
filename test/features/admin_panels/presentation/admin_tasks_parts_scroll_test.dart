import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);
  AdminItem task(String id, String name) => AdminItem(
    id: 't:$id',
    kind: 'task',
    seq: 1,
    removed: false,
    fields: {'id': id, 'name': name, 'change': 'change of $name'},
  );
  AdminItem dash({bool stale = false}) => AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {
      'working': [],
      'stale': stale,
      'sessions': [
        {
          'name': 'S',
          'ctx': 1,
          'counts': {},
          'todo': [],
          'rows': [
            {
              'state': 'review',
              'goal': 'waiting row',
              'name': 'waiting row',
              'about': 'x',
              'waits': 'you',
            },
          ],
        },
      ],
    },
  );
  Future<void> tapKey(WidgetTester t, String k) async {
    await t.tap(find.byKey(ValueKey(k)));
    await t.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(
    k.endsWith('list') ? PageStorageKey<String>(k) : ValueKey<String>(k),
  );

  rig.scene(
    'the review line scrolls All tasks to Your review on a small screen',
    (tester) async {
      rig.load([
        for (var i = 10; i < 40; i++) task('T-M-0$i', 'task $i'),
        dash(),
      ]);
      await rig.open(tester, size: const Size(412, 500));
      await rig.tapTab(tester, 'Tasks');
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('admin-tasks-review-more')),
        200,
        scrollable: find
            .descendant(
              of: key('admin-tasks-list'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'admin-tasks-review-more');
      expect(key('admin-tasks-all-list'), findsOneWidget);
      expect(
        find.text('waiting row').hitTestable(),
        findsOneWidget,
        reason: 'the Your review group is on the screen',
      );
    },
  );

  rig.scene('All tasks keeps its scroll place after another panel', (
    tester,
  ) async {
    final items = [for (var i = 10; i < 40; i++) task('T-M-0$i', 'task $i')];
    rig.load(items);
    await rig.open(tester, size: const Size(412, 500));
    await rig.tapTab(tester, 'Tasks');
    await tapKey(tester, 'admin-tasks-part-all');
    await tester.drag(key('admin-tasks-all-list'), const Offset(0, -300));
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(find.text('task 20')).dy;
    await rig.tapTab(tester, 'Questions');
    await rig.tapTab(tester, 'Tasks');
    expect(tester.getTopLeft(find.text('task 20')).dy, y);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 1600);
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
  Future<void> begin(WidgetTester t, List<AdminItem> items) async {
    rig.load(items);
    await rig.open(t, size: size);
    await rig.tapTab(t, 'Tasks');
  }

  Future<void> tapKey(WidgetTester t, String k) async {
    await t.tap(find.byKey(ValueKey(k)));
    await t.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(
    k.endsWith('list') ? PageStorageKey<String>(k) : ValueKey<String>(k),
  );

  Future<void> arrive(WidgetTester t, List<AdminItem> items) async {
    rig.loadFresh(items);
    await rig.container.read(adminPanelsProvider.notifier).refresh();
    await t.pumpAndSettle();
  }

  rig.scene('first opening: Your go when something waits', (tester) async {
    await begin(tester, [task('T-M-001', 'first task')]);
    expect(key('admin-tasks-list'), findsOneWidget);
  });

  rig.scene('first opening: All tasks when nothing waits', (tester) async {
    await begin(tester, [dash()]);
    expect(key('admin-tasks-all-list'), findsOneWidget);
  });

  rig.scene('seen items: stays on the part he left', (tester) async {
    await begin(tester, [task('T-M-001', 'first task')]);
    await tapKey(tester, 'admin-tasks-part-all');
    await rig.tapTab(tester, 'Questions');
    await rig.tapTab(tester, 'Tasks');
    expect(key('admin-tasks-all-list'), findsOneWidget);
  });

  rig.scene('a new unseen item opens Your go again', (tester) async {
    await begin(tester, [task('T-M-001', 'first task')]);
    await tapKey(tester, 'admin-tasks-part-all');
    await rig.tapTab(tester, 'Questions');
    await arrive(tester, [
      task('T-M-001', 'first task'),
      task('T-M-002', 'second task'),
    ]);
    await rig.tapTab(tester, 'Tasks');
    expect(key('admin-tasks-list'), findsOneWidget);
    expect(find.text('second task'), findsOneWidget);
  });

  rig.scene(
    'an item arriving while the page is open does not switch the part',
    (tester) async {
      await begin(tester, [task('T-M-001', 'first task')]);
      await tapKey(tester, 'admin-tasks-part-all');
      await arrive(tester, [
        task('T-M-001', 'first task'),
        task('T-M-002', 'second task'),
      ]);
      expect(key('admin-tasks-all-list'), findsOneWidget);
      expect(find.text('Your go 2'), findsOneWidget);
    },
  );

  rig.scene('one card per sender, Manager then AI Control then Support', (
    tester,
  ) async {
    await begin(tester, [
      task('T-S-001', 's task'),
      task('T-C-001', 'c task'),
      task('T-M-001', 'm task'),
      task('T-M-002', 'm two'),
    ]);
    expect(key('admin-tasks-from-M'), findsOneWidget);
    expect(key('admin-tasks-from-C'), findsOneWidget);
    expect(key('admin-tasks-from-S'), findsOneWidget);
    final mDy = tester
        .getTopLeft(find.byKey(const ValueKey('admin-tasks-from-M')))
        .dy;
    final cDy = tester
        .getTopLeft(find.byKey(const ValueKey('admin-tasks-from-C')))
        .dy;
    final sDy = tester
        .getTopLeft(find.byKey(const ValueKey('admin-tasks-from-S')))
        .dy;
    expect(mDy < cDy, true);
    expect(cDy < sDy, true);
    expect(find.textContaining('From Manager'), findsOneWidget);
    expect(find.textContaining('Tap a task, then Go or Discard'), findsWidgets);
  });

  rig.scene('one row open at a time', (tester) async {
    await begin(tester, [
      task('T-M-001', 'first task'),
      task('T-M-002', 'second task'),
    ]);
    expect(key('admin-task-go-T-M-001'), findsNothing);
    await tester.tap(find.text('first task'));
    await tester.pumpAndSettle();
    expect(key('admin-task-go-T-M-001'), findsOneWidget);
    expect(key('admin-task-discard-T-M-001'), findsOneWidget);
    await tester.tap(find.text('second task'));
    await tester.pumpAndSettle();
    expect(key('admin-task-go-T-M-001'), findsNothing);
    expect(key('admin-task-go-T-M-002'), findsOneWidget);
  });

  rig.scene('the review row shows All tasks at that group', (tester) async {
    await begin(tester, [task('T-M-001', 'first task'), dash()]);
    expect(
      find.byKey(const ValueKey('admin-tasks-review-more')),
      findsOneWidget,
    );
    expect(find.textContaining('1 task'), findsWidgets);
    await tapKey(tester, 'admin-tasks-review-more');
    expect(key('admin-tasks-all-list'), findsOneWidget);
    expect(find.text('waiting row'), findsOneWidget);
  });

  rig.scene('no review row when the computer data is old', (tester) async {
    await begin(tester, [task('T-M-001', 'first task'), dash(stale: true)]);
    expect(find.byKey(const ValueKey('admin-tasks-review-more')), findsNothing);
    expect(find.text('first task'), findsOneWidget);
  });

  rig.scene('no review row when the group is empty', (tester) async {
    await begin(tester, [task('T-M-001', 'first task')]);
    expect(find.byKey(const ValueKey('admin-tasks-review-more')), findsNothing);
  });

  rig.scene('each part keeps its scroll place after another panel', (
    tester,
  ) async {
    final items = [for (var i = 10; i < 40; i++) task('T-M-0$i', 'task $i')];
    rig.load(items);
    await rig.open(tester, size: const Size(412, 500));
    await rig.tapTab(tester, 'Tasks');
    await tester.drag(key('admin-tasks-list'), const Offset(0, -300));
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(find.text('task 20')).dy;
    await rig.tapTab(tester, 'Questions');
    await rig.tapTab(tester, 'Tasks');
    expect(tester.getTopLeft(find.text('task 20')).dy, y);
  });
  rig.scene('review row also when Your go is empty', (tester) async {
    await begin(tester, [dash()]);
    await tapKey(tester, 'admin-tasks-part-go');
    expect(find.text('No task needs your go right now'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('admin-tasks-review-more')),
      findsOneWidget,
    );
    await tapKey(tester, 'admin-tasks-review-more');
    expect(key('admin-tasks-all-list'), findsOneWidget);
    expect(find.text('waiting row'), findsOneWidget);
  });
}

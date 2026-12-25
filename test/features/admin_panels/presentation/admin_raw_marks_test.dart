import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 4000);
  final rig = QRig();
  setUp(rig.setUp);

  const m = 'x **bold** and `code` y';

  AdminItem task(String id, String name) => AdminItem(
    id: 't:$id',
    kind: 'task',
    seq: 1,
    removed: false,
    fields: {'id': id, 'name': name, 'change': 'change $name'},
  );

  AdminItem dash() => AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {
      'working': [],
      'stale': false,
      'sessions': [
        {
          'name': 'S',
          'ctx': 1,
          'counts': {},
          'todo': [
            {
              'list': 'list $m',
              'open': ['todo $m'],
            },
          ],
          'rows': [
            {
              'state': 'running',
              'goal': 'row $m',
              'name': 'row $m',
              'about': 'about $m',
              'waits': '',
            },
          ],
        },
      ],
    },
  );

  Future<void> begin(WidgetTester t) async {
    rig.load([
      task('T-M-001', 'go $m'),
      dash(),
      rig.q('Q-1', question: 'ask $m', topic: 'chat', sub: 's1', at: 1),
    ]);
    await rig.open(t, size: size);
    // lands on the Questions tab
  }

  void noMarks(String where) {
    expect(
      find.textContaining('**', findRichText: true),
      findsNothing,
      reason: where,
    );
    expect(
      find.textContaining('`', findRichText: true),
      findsNothing,
      reason: where,
    );
  }

  Future<void> tapKey(WidgetTester t, String k) async {
    await t.tap(find.byKey(ValueKey(k)));
    await t.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(
    k.endsWith('list') ? PageStorageKey<String>(k) : ValueKey<String>(k),
  );

  rig.scene('question list and question page', (tester) async {
    await begin(tester);
    noMarks('list');
    expect(find.textContaining('bold', findRichText: true), findsWidgets);
    await tester.tap(find.textContaining('ask x', findRichText: true));
    await tester.pumpAndSettle();
    noMarks('page');
  });

  rig.scene('Your go, closed and opened row', (tester) async {
    await begin(tester);
    await rig.tapTab(tester, 'Tasks');
    noMarks('closed');
    await tester.tap(find.textContaining('go x', findRichText: true));
    await tester.pumpAndSettle();
    noMarks('opened');
  });

  rig.scene('All tasks', (tester) async {
    await begin(tester);
    await rig.tapTab(tester, 'Tasks');
    await tapKey(tester, 'admin-tasks-part-all');
    expect(find.textContaining('row x', findRichText: true), findsWidgets);
    noMarks('all');
  });

  rig.scene('Task details', (tester) async {
    await begin(tester);
    await rig.tapTab(tester, 'Tasks');
    await tapKey(tester, 'admin-tasks-part-all');
    await tester.tap(find.textContaining('row x', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(key('admin-task-details-back'), findsOneWidget);
    noMarks('details');
  });
}

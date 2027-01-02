import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);
  Future<void> tapKey(WidgetTester t, String k) async {
    await t.tap(find.byKey(ValueKey(k)));
    await t.pumpAndSettle();
  }

  Finder key(String k) => find.byKey(
    k.endsWith('list') ? PageStorageKey<String>(k) : ValueKey<String>(k),
  );

  rig.scene('All tasks keeps its scroll place after another panel', (
    tester,
  ) async {
    rig.load([
      AdminItem(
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
              'todo': [],
              'rows': [
                for (var i = 10; i < 40; i++)
                  {
                    'state': 'pending',
                    'goal': 'task $i',
                    'name': 'task $i',
                    'about': 'x',
                  },
              ],
            },
          ],
        },
      ),
    ]);
    await rig.open(tester, size: const Size(412, 500));
    await rig.tapTab(tester, 'Tasks');
    await tapKey(tester, 'admin-tasks-part-all');
    await tester.ensureVisible(find.text('Show all 30'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show all 30'));
    await tester.pumpAndSettle();
    await tester.drag(key('admin-tasks-all-list'), const Offset(0, -300));
    await tester.pumpAndSettle();
    final y = tester.getTopLeft(find.text('task 15')).dy;
    await rig.tapTab(tester, 'Questions');
    await rig.tapTab(tester, 'Tasks');
    expect(tester.getTopLeft(find.text('task 15')).dy, y);
  });
}

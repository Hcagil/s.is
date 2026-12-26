import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
    expect(
      find.textContaining('ask x bold and code y', findRichText: true),
      findsWidgets,
    );
    noMarks('page');
  });

  rig.scene('Your go, closed and opened row', (tester) async {
    await begin(tester);
    await rig.tapTab(tester, 'Tasks');
    noMarks('closed');
    await tester.tap(find.textContaining('go x', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-task-go-T-M-001')), findsOneWidget);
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

  rig.scene('list, question page link, chat head show plain words', (
    tester,
  ) async {
    const raw = 'name **bold** `code` 3 * 4 snake_case *';
    const plain = 'name bold code 3 * 4 snake_case *';
    final item = AdminItem(
      id: 'c:c1',
      kind: 'talk',
      seq: 1,
      removed: false,
      fields: {
        'id': 'c1',
        'topic': raw,
        'at': 1000,
        'unread': false,
        'waiting': 0,
        'conv': true,
        'hist_at': 1,
      },
    );
    rig.load([
      item,
      rig.q(
        'Q-1',
        question: 'ask one',
        conv: 'c1',
        topic: 'chat',
        sub: 's1',
        at: 1,
      ),
    ]);
    await rig.open(tester, size: size);
    await tester.tap(find.textContaining('ask one', findRichText: true));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('admin-question-conv-Q-1')),
      findsOneWidget,
    );
    expect(find.textContaining(plain, findRichText: true), findsWidgets);
    noMarks('question page');
    await tapKey(tester, 'admin-question-conv-Q-1');
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    expect(find.textContaining(plain, findRichText: true), findsWidgets);
    noMarks('chat head');
    await tapKey(tester, 'admin-talk-back');
    await tapKey(tester, 'admin-questions-back');
    await rig.tapTab(tester, 'Talk');
    expect(find.textContaining(plain, findRichText: true), findsWidgets);
    noMarks('talk list');
  });

  rig.scene('what only looks like a mark stays as typed', (tester) async {
    const s = 'is 3 * 4 in snake_case or a * star';
    rig.load([rig.q('Q-1', question: s, topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, size: size);
    expect(
      find.textContaining(s, findRichText: true),
      findsWidgets,
      reason: 'list',
    );
    await tester.tap(find.textContaining(s, findRichText: true).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-questions-back')), findsOneWidget);
    expect(
      find.textContaining(s, findRichText: true),
      findsWidgets,
      reason: 'page',
    );
  });
}

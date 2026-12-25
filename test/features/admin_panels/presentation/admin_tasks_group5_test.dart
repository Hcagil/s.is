import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

class NeverSeen extends FakeAdminSeenStore {
  @override
  Future<Map<String, Set<String>>?> load() =>
      Completer<Map<String, Set<String>>?>().future;
}

const size = Size(412, 1600);
final rig = QRig();

void main() {
  setUp(rig.setUp);

  final task = AdminItem(
    id: 't:T-M-001',
    kind: 'task',
    seq: 1,
    removed: false,
    fields: {'id': 'T-M-001', 'name': 'first task', 'change': 'change'},
  );

  final dash = AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {
      'working': [],
      'stale': false,
      'sessions': [
        {
          'name': 'Session Alpha (Coordinator) with a very long name',
          'ctx': 1,
          'counts': {'running': 1, 'review': 1, 'blocked': 1, 'pending': 1},
          'todo': [],
          'rows': [
            {
              'state': 'running',
              'goal': 'job 1',
              'name': 'job 1',
              'about': 'x',
              'waits': '',
            },
            {
              'state': 'review',
              'goal': 'job 2',
              'name': 'job 2',
              'about': 'x',
              'waits': '',
            },
            {
              'state': 'blocked',
              'goal': 'job 3',
              'name': 'job 3',
              'about': 'x',
              'waits': '',
            },
            {
              'state': 'pending',
              'goal': 'job 4',
              'name': 'job 4',
              'about': 'x',
              'waits': '',
            },
          ],
        },
      ],
    },
  );

  rig.scene('reading order: Your go stands first on All tasks', (tester) async {
    rig.load([task, dash]);
    await rig.open(tester, size: size);
    await rig.tapTab(tester, 'Tasks');
    await tester.tap(find.byKey(const ValueKey('admin-tasks-part-all')));
    await tester.pumpAndSettle();
    final go = tester
        .getTopLeft(find.byKey(const ValueKey('admin-tasks-group-go')))
        .dy;
    for (final job in ['job 1', 'job 2', 'job 3', 'job 4']) {
      expect(go, lessThan(tester.getTopLeft(find.text(job)).dy), reason: job);
    }
  });

  rig.scene('the opened row turns its arrow', (tester) async {
    rig.load([task]);
    await rig.open(tester, size: size);
    await rig.tapTab(tester, 'Tasks');

    Set<IconData?> icons() => find
        .descendant(
          of: find.byKey(const ValueKey('admin-task-T-M-001')),
          matching: find.byType(Icon),
        )
        .evaluate()
        .map((e) => (e.widget as Icon).icon)
        .toSet();

    final closed = icons();
    expect(closed, isNotEmpty);

    await tester.tap(find.text('first task'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admin-task-go-T-M-001')), findsOneWidget);
    expect(icons(), isNot(equals(closed)));
  });

  rig.scene('seen marks not loaded: no switch to Your go', (tester) async {
    rig.seen = NeverSeen();
    rig.rebuild();

    rig.load([task, dash]);
    await rig.open(tester, size: size);
    await rig.tapTab(tester, 'Tasks');

    expect(
      find.byKey(const PageStorageKey<String>('admin-tasks-list')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('admin-tasks-part-all')));
    await tester.pumpAndSettle();

    await rig.tapTab(tester, 'Questions');
    await rig.tapTab(tester, 'Tasks');

    expect(
      find.byKey(const PageStorageKey<String>('admin-tasks-all-list')),
      findsOneWidget,
    );
  });

  rig.scene(
    'All tasks in Turkish shows no English state words, long name shown',
    (tester) async {
      rig.load([dash]);

      await rig.open(tester, size: size, locale: Locale('tr'), atHome: true);

      // Open base page
      await tester.tap(find.byKey(const ValueKey('base-open')));
      await tester.pumpAndSettle();

      // Navigate to Tasks tab
      await tester.tap(find.byKey(const ValueKey('admin-bar-3')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const PageStorageKey<String>('admin-tasks-all-list')),
        findsOneWidget,
      );

      final texts = find
          .byType(RichText)
          .evaluate()
          .map((e) => (e.widget as RichText).text.toPlainText())
          .join(' | ');

      for (final w in ['running', 'review', 'blocked', 'pending']) {
        expect(
          RegExp('\\b$w\\b', caseSensitive: false).hasMatch(texts),
          isFalse,
          reason: texts,
        );
      }

      expect(texts, contains('job 1'));
    },
  );
}

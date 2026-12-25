// test/features/admin_panels/presentation/admin_page_walk_states_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/page_walk.dart';

import 'admin_page_walk_test.dart' show rig, tab, key;

AdminItem inGroup(AdminItem i, String g) => AdminItem(
  id: i.id,
  kind: i.kind,
  seq: i.seq,
  removed: i.removed,
  fields: {...i.fields, 'group': g},
);

List<AdminItem> grouped() => [
  inGroup(rig.q('Q-1', topic: 'chat', sub: 's1', at: 3), 'urgent'),
  inGroup(rig.q('Q-2', topic: 'chat', sub: 's1', at: 2), 'job'),
  inGroup(
    rig.q(
      'Q-3',
      topic: 'release',
      sub: 's2',
      at: 1,
      question: 'A long question that needs more than one line so we can see how it wraps on a narrow phone screen?',
    ),
    'norush',
  ),
];

AdminItem dash(bool stale) => AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {
    'working': [],
    'stale': stale,
    'sessions': [
      {
        'name': 'Manager session with a long name',
        'ctx': 120,
        'counts': {'running': 1},
        'todo': [
          {
            'list': 'Release list',
            'open': ['write the notes'],
          },
        ],
        'rows': [
          {
            'state': 'running',
            'goal': 'a running task with a long name that goes on and on',
            'name': 'a running task with a long name that goes on and on',
            'about': 'what it is about',
            'waits': '',
          },
        ],
      },
    ],
  },
);

final states =
    <
      String,
      ({
        List<AdminItem> Function() data,
        bool locked,
        void Function()? before,
        Future<void> Function(WidgetTester) go,
      })
    >{
      'Questions job group': (
        data: grouped,
        locked: false,
        before: null,
        go: (tester) async {
          await key(tester, 'admin-questions-filter-job');
          expect(find.text('text Q-2'), findsOneWidget);
        },
      ),
      'Questions all groups': (
        data: grouped,
        locked: false,
        before: null,
        go: (tester) async {
          await key(tester, 'admin-questions-filter-all');
          expect(find.text('text Q-1'), findsOneWidget);
          expect(find.text('text Q-2'), findsOneWidget);
        },
      ),
      'Questions unsent row': (
        data: grouped,
        locked: false,
        before: null,
        go: (tester) async {
          await rig.openRow(tester, 'Q-1');
          await rig.pick(tester, 'a');
          await rig.tapBack(tester);
          expect(
            find.byKey(const ValueKey('admin-question-not-sent-Q-1')),
            findsOneWidget,
          );
        },
      ),
      'Questions unsent mark on another group': (
        data: grouped,
        locked: false,
        before: null,
        go: (tester) async {
          await rig.openRow(tester, 'Q-1');
          await rig.pick(tester, 'a');
          await rig.tapBack(tester);
          await key(tester, 'admin-questions-filter-job');
          expect(
            find.byKey(const ValueKey('admin-draft-mark')),
            findsOneWidget,
          );
        },
      ),
      'Questions last page of a round': (
        data: () => [
          rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
          rig.q('Q-2', topic: 'chat', sub: 's2', at: 2),
          rig.q('Q-3', topic: 'chat', sub: 's3', at: 1),
        ],
        locked: false,
        before: null,
        go: (tester) async {
          await rig.openRow(tester, 'Q-1');
          await rig.pick(tester, 'a');
          await tester.fling(
            find.byType(PageView),
            const Offset(-400, 0),
            1000,
          );
          await tester.pumpAndSettle();
          await rig.pick(tester, 'b');
          await tester.fling(
            find.byType(PageView),
            const Offset(-400, 0),
            1000,
          );
          await tester.pumpAndSettle();
          await tester.fling(
            find.byType(PageView),
            const Offset(-400, 0),
            1000,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('admin-end-not-sent')),
            findsOneWidget,
          );
        },
      ),
      'Questions empty': (
        data: () => [],
        locked: false,
        before: null,
        go: (tester) async {
          expect(find.text('No open questions'), findsOneWidget);
        },
      ),
      'Dashboard old data': (
        data: () => [dash(true)],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Dashboard');
          expect(
            find.byKey(const ValueKey('admin-dash-stale')),
            findsOneWidget,
          );
        },
      ),
      'Tasks old data': (
        data: () => [dash(true)],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Tasks');
          expect(
            find.byKey(const ValueKey('admin-tasks-stale')),
            findsOneWidget,
          );
        },
      ),
      'Tasks empty': (
        data: () => [],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Tasks');
          expect(find.text('There are no tasks right now'), findsOneWidget);
        },
      ),
      'Talk empty': (
        data: () => [],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Talk');
          expect(
            find.text('No conversations yet. Write below to start one.'),
            findsOneWidget,
          );
        },
      ),
      'Cards empty': (
        data: () => [],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Cards');
          expect(find.text('No cards yet'), findsOneWidget);
        },
      ),
      'Dashboard empty': (
        data: () => [],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Dashboard');
          expect(find.text('Nothing open'), findsOneWidget);
        },
      ),
      'Cards filter sheet': (
        data: () => [
          AdminItem(
            id: 'k:C-1',
            kind: 'card',
            seq: 1,
            removed: false,
            fields: {
              'id': 'C-1',
              'type': 'rule',
              'state': 'active',
              'applies': 'M, L',
              'when': ['lead'],
              'one_liner': 'alpha first rule',
              'words': ['owner said beta'],
              'allows': 'do gamma',
              'forbids': 'avoid delta',
            },
          ),
        ],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Cards');
          await key(tester, 'admin-cards-filter-button');
          expect(
            find.byKey(const ValueKey('admin-cards-filter-sheet')),
            findsOneWidget,
          );
        },
      ),
      'Conversation rename window': (
        data: () => [rig.convItem('c1')],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Talk');
          await tester.longPress(
            find.byKey(const ValueKey('admin-conv-tile-c1')),
          );
          await tester.pumpAndSettle();
          await key(tester, 'admin-conv-rename');
          expect(
            find.byKey(const ValueKey('admin-rename-dialog')),
            findsOneWidget,
          );
        },
      ),
      'Lock page': (
        data: () => [],
        locked: true,
        before: () => rig.unlock.result = AdminUnlockResult.cancelled,
        go: (tester) async {
          expect(find.text('Unlock'), findsOneWidget);
        },
      ),
      'Linking page': (
        data: () => [],
        locked: true,
        before: () => rig.repo.statusResult = const Ok(
          AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
        ),
        go: (tester) async {
          expect(find.text('Link this phone'), findsOneWidget);
        },
      ),
      'Dashboard scrolled down': (
        data: () => [dash(false)],
        locked: false,
        before: null,
        go: (tester) async {
          await tab(tester, 'Dashboard');
          await tester.drag(
            find.byType(Scrollable).hitTestable().first,
            const Offset(0, -3000),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('admin-panel-3')), findsOneWidget);
        },
      ),
    };

void main() {
  setUpAll(loadAppFonts);
  setUp(rig.setUp);
  for (final stateEntry in states.entries) {
    for (final w in [320.0, 360.0, 412.0]) {
      for (final s in [1.0, 1.3, 2.0]) {
        rig.scene('page walk state: ${stateEntry.key} ${w.toInt()} x$s', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = s;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          rig.load(stateEntry.value.data());
          stateEntry.value.before?.call();
          await rig.open(
            tester,
            size: Size(w, 800),
            locked: stateEntry.value.locked,
          );
          await stateEntry.value.go(tester);
          final faults = await pageFaults(
            tester,
            contrast: false,
            allowKind: (text, style) => text == 'bold' && style.fontSize == 14,
            allowCut: (text, lines) =>
                s == 2.0 ||
                (stateEntry.key.startsWith('Q') && lines == 3) ||
                (stateEntry.key.startsWith('Tasks') && lines == 2),
          );
          expect(faults, isEmpty, reason: faults.join('\n'));
        });
      }
    }
  }
}

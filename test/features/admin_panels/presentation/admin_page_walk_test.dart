import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/page_walk.dart';
import '../../../support/question_links_rig.dart' show says;

final rig = QRig();

Future<void> tab(WidgetTester t, String label) async {
  final f = find.descendant(
    of: find.byKey(const ValueKey('admin-bottom-bar')),
    matching: find.text(label),
  );
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> key(WidgetTester t, String k) async {
  await t.tap(find.byKey(ValueKey(k)));
  await t.pumpAndSettle();
}

List<AdminItem> data() {
  return [
    rig.convItem('c1'),
    says(
      'c1',
      'm1',
      'A message with **bold** words and a longer second sentence to wrap.',
    ),
    rig.q('Q-1', topic: 'chat', sub: 's1', conv: 'c1', at: 2),
    rig.q(
      'Q-2',
      question: 'A long question that needs more than one line so we can see how it wraps on a narrow phone screen?',
      topic: 'release',
      sub: 's2',
      at: 1,
    ),
    AdminItem(
      id: 'dashboard',
      kind: 'dashboard',
      seq: 1,
      removed: false,
      fields: {
        'working': [],
        'stale': false,
        'usage': {
          'rateLimits': [
            {
              'kind': 'five_hour',
              'percentUsed': 42,
              'resetsAt': '2026-11-15T14:30:00Z',
            },
          ],
        },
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
              for (var i = 0; i < 5; i++)
                {
                  'state': 'pending',
                  'goal': 'a later task number $i',
                  'name': 'a later task number $i',
                  'about': 'what it is about',
                  'waits': '',
                },
            ],
          },
        ],
      },
    ),
    AdminItem(
      id: 't:T-M-001',
      kind: 'task',
      seq: 1,
      removed: false,
      fields: {
        'id': 'T-M-001',
        'name': 'a task that waits for your go with a long name',
        'change': 'A long description of the change, long enough to take more than two lines on a narrow phone screen for sure.',
      },
    ),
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
  ];
}

/// The header icon has its own test below.
const connection = 'Connected through the cloud server';

final pages = <String, Future<void> Function(WidgetTester)>{
  'Questions list': (t) async {},
  'Question page': (t) => rig.openRow(t, 'Q-1'),
  'Dashboard': (t) => tab(t, 'Dashboard'),
  'Talk list': (t) => tab(t, 'Talk'),
  'Conversation': (t) async {
    await tab(t, 'Talk');
    await key(t, 'admin-conv-tile-c1');
  },
  'Tasks your go': (t) async {
    await tab(t, 'Tasks');
    await t.tap(
      find.textContaining('waits for your go', findRichText: true).first,
    );
    await t.pumpAndSettle();
  },
  'All tasks': (t) async {
    await tab(t, 'Tasks');
    await key(t, 'admin-tasks-part-all');
  },
  'Task details': (t) async {
    await tab(t, 'Tasks');
    await key(t, 'admin-tasks-part-all');
    await t.tap(
      find.textContaining('a running task', findRichText: true).first,
    );
    await t.pumpAndSettle();
  },
  'Cards': (t) => tab(t, 'Cards'),
  'Card opened': (t) async {
    await tab(t, 'Cards');
    await key(t, 'admin-card-tile-C-1');
  },
};

void main() {
  setUpAll(loadAppFonts);
  setUp(rig.setUp);
  rig.scene('header: the connection icon tap area is at least 48 high', (
    tester,
  ) async {
    rig.load(data());
    await rig.open(tester, size: const Size(360, 800));
    final faults = await pageFaults(
      tester,
      contrast: false,
      allowKind: (_, _) => true,
      allowCut: (_, _) => true,
    );
    final icon = faults.where((f) => f.contains(connection)).toList();
    expect(icon, isEmpty, reason: icon.join('\n'));
  });
  for (final page in pages.entries) {
    for (final w in [320.0, 360.0, 412.0]) {
      for (final s in [1.0, 1.3, 2.0]) {
        rig.scene('page walk: ${page.key} ${w.toInt()} x$s', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = s;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          rig.load(data());
          await rig.open(tester, size: Size(w, 800));
          await page.value(tester);
          final faults = await pageFaults(
            tester,
            contrast: false,
            skipTouch: (n) => n.contains(connection),
            allowKind: (text, style) => text == 'bold' && style.fontSize == 14,
            allowCut: (text, lines) =>
                s == 2.0 ||
                ((page.key == 'Tasks your go' || page.key == 'All tasks') &&
                    lines == 2) ||
                (page.key == 'Questions list' && lines == 3),
          );
          expect(faults, isEmpty, reason: faults.join('\n'));
        });
      }
    }
  }
}

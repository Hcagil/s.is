import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart';

import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart' show says;
import 'admin_page_walk_test.dart' show rig, pages;

/// The data used by the walk tests – copied from admin_page_walk_test.dart.
/// Accepts an optional `words` parameter to generate more card words.
List<AdminItem> data({int words = 1}) {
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
        'allows': words == 1
            ? 'do gamma'
            : 'do gamma and then more of it ' * words,
        'forbids': words == 1
            ? 'avoid delta'
            : 'avoid delta and all like it ' * words,
      },
    ),
  ];
}

void main() {
  setUpAll(loadAppFonts);
  setUp(rig.setUp);

  // Lower‑part scenes for long pages – scroll and check faults.
  const lowerPages = {'Dashboard', 'Questions list', 'All tasks'};
  for (final name in lowerPages) {
    for (final w in [320.0, 360.0]) {
      for (final s in [1.0, 1.3]) {
        rig.scene('page walk lower light: $name ${w.toInt()} x$s', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = s;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          rig.brightness = Brightness.light;
          rig.load(data());
          final high = name == 'Dashboard' || name == 'Card opened'
              ? 300.0
              : 480.0;
          await rig.open(tester, size: Size(w, high));
          await pages[name]!(tester);
          final sc = find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .last;
          await tester.drag(sc, const Offset(0, -2000));
          await tester.pumpAndSettle();
          expect(
            tester.state<ScrollableState>(sc).position.pixels,
            greaterThan(0),
            reason: 'the page scrolled',
          );
          final faults = await pageFaults(
            tester,
            contrast: false,
            skipTouch: (n) => n.contains('Connected through the cloud server'),
            allowKind: (text, style) => text == 'bold' && style.fontSize == 14,
            allowCut: (text, lines) =>
                s == 2.0 ||
                ((name == 'Tasks your go' || name == 'All tasks') &&
                    lines == 2) ||
                (name == 'Questions list' && lines == 3),
          );
          final kept = faults.where((f) => !f.startsWith('touch:')).toList();
          expect(kept, isEmpty, reason: kept.join('\n'));
        });
      }
    }
  }

  // Separate set for the opened card, in both themes.
  for (final theme in Brightness.values) {
    for (final w in [320.0, 360.0]) {
      for (final s in [1.0, 1.3]) {
        rig.scene('page walk lower card ${theme.name} ${w.toInt()} x$s', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = s;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          rig.brightness = theme;
          rig.load(data(words: 30));
          await rig.open(tester, size: Size(w, 480));
          await pages['Card opened']!(tester);
          final sc = find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first;
          await tester.drag(sc, const Offset(0, -2000));
          await tester.pumpAndSettle();
          expect(
            tester.state<ScrollableState>(sc).position.pixels,
            greaterThan(0),
            reason: 'the page scrolled',
          );
          final faults = await pageFaults(
            tester,
            contrast: false,
            skipTouch: (n) => n.contains('Connected through the cloud server'),
            allowKind: (text, style) => text == 'bold' && style.fontSize == 14,
            allowCut: (text, lines) => s == 2.0,
          );
          final kept = faults.where((f) => !f.startsWith('touch:')).toList();
          expect(kept, isEmpty, reason: kept.join('\n'));
        });
      }
    }
  }
}

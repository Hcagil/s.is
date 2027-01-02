import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart' show k;
import '../../../support/page_walk.dart' show loadAppFonts;

AdminItem item(String id, String kind, Map<String, Object?> fields) =>
    AdminItem(id: id, kind: kind, seq: 1, removed: false, fields: fields);
const goTask = 'Add a print button to every album';
List<AdminItem> data() => [
  item('k:C-1', 'card', {
    'id': 'C-1',
    'type': 'rule',
    'state': 'active',
    'applies': 'M, L',
    'when': ['lead'],
    'one_liner': 'alpha first rule',
    'words': ['owner said beta'],
    'allows': 'do gamma',
    'forbids': 'avoid delta',
  }),
  item('t:T-M-001', 'task', {
    'id': 'T-M-001',
    'name': goTask,
    'change': 'What changes when it is done.',
  }),
  item('t:T-M-002', 'task', {
    'id': 'T-M-002',
    'name': 'Another waiting task',
    'change': 'Something else.',
  }),
  item('dashboard', 'dashboard', {
    'working': [],
    'stale': false,
    'sessions': [
      {
        'name': 'A',
        'ctx': 120,
        'counts': {'running': 1, 'pending': 1},
        'todo': [],
        'rows': [
          {
            'state': 'running',
            'goal': 'a running task',
            'name': 'a running task',
            'about': 'x',
            'waits': '',
          },
          {
            'state': 'pending',
            'goal': 'a later task',
            'name': 'a later task',
            'about': 'y',
            'waits': '',
          },
        ],
      },
    ],
  }),
];

/// A card is what it is: a rounded, visible surface.
bool isCard(Widget w) {
  if (w is Material) {
    final shape = w.shape;
    if (shape is RoundedRectangleBorder) {
      final borderRadius = shape.borderRadius;
      if (borderRadius is BorderRadius) {
        if (borderRadius.topLeft.x > 0) {
          final color = w.color;
          if (color != null && color.a > 0) {
            return true;
          }
        }
      }
    }
  }
  return false;
}

/// The card around [f].
Finder cardAround(Finder f) =>
    find.ancestor(of: f, matching: find.byWidgetPredicate(isCard)).first;

void main() {
  setUpAll(loadAppFonts);
  final rig = QRig();
  setUp(rig.setUp);

  Future<void> open(WidgetTester t, String tab) async {
    rig.load(data());
    await rig.open(t, size: const Size(412, 900));
    await rig.tapTab(t, tab);
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    await t.tap(k(key));
    await t.pumpAndSettle();
  }

  rig.scene('look 34: the two sliders open a filter as wide as the screen', (
    tester,
  ) async {
    await open(tester, 'Cards');
    final search = k('admin-cards-search');
    final button = k('admin-cards-filter-button');
    final searchRect = tester.getRect(search);
    final buttonRect = tester.getRect(button);
    expect(buttonRect.left, greaterThanOrEqualTo(searchRect.right - 1));
    expect(
      buttonRect.center.dy,
      inInclusiveRange(searchRect.top, searchRect.bottom),
    );
    await tapKey(tester, 'admin-cards-filter-button');
    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(k('admin-cards-filter-sheet'), findsOneWidget);
    final r = tester.getRect(
      find.descendant(of: sheet, matching: find.byType(Material)).first,
    );
    expect(r.left, 0);
    expect(r.right, 412);
  });

  rig.scene(
    'look 58: the card list and the page of a card are in the new look',
    (tester) async {
      await open(tester, 'Cards');
      final primary = Theme.of(tester.element(k('admin-card-tile-C-1')))
          .colorScheme
          .primary;
      final icon = find
          .descendant(of: k('admin-card-tile-C-1'), matching: find.byType(Icon))
          .first;
      expect(
        tester.widget<Icon>(icon).color?.toARGB32(),
        equals(primary.toARGB32()),
      );
      await tapKey(tester, 'admin-card-tile-C-1');
      final parts = ['Applies to', 'When', 'Your words', 'Allows', 'Forbids'];
      final rects = <Rect>{};
      for (final part in parts) {
        final m = tester.widget<Material>(cardAround(find.text(part)));
        final shape = m.shape! as RoundedRectangleBorder;
        expect(
          (shape.borderRadius as BorderRadius).topLeft.x,
          greaterThan(0),
          reason: part,
        );
        expect(shape.side.style, BorderStyle.solid, reason: 'a thin outline');
        rects.add(tester.getRect(cardAround(find.text(part))));
      }
      expect(rects.length, 5, reason: 'each part in its own card');
    },
  );

  rig.scene(
    'look 51: two tabs, Waits for you and Other tasks, with cards in groups',
    (tester) async {
      await open(tester, 'Tasks');
      expect(
        find.descendant(
          of: k('admin-tasks-part-go'),
          matching: find.textContaining('Waits for you'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: k('admin-tasks-part-all'),
          matching: find.textContaining('Other tasks'),
        ),
        findsOneWidget,
      );
      expect(find.byType(ChoiceChip), findsNWidgets(2));
      expect(
        find.descendant(
          of: cardAround(find.text(goTask)),
          matching: k('admin-tasks-from-M'),
        ),
        findsOneWidget,
        reason: 'the heading is in the card',
      );
      expect(find.text('a running task'), findsNothing);
      await tapKey(tester, 'admin-tasks-part-all');
      expect(find.text(goTask), findsNothing);
      final groups = {
        'a running task': 'admin-tasks-group-working',
        'a later task': 'admin-tasks-group-notStarted',
      };
      for (final entry in groups.entries) {
        expect(
          find.descendant(
            of: cardAround(find.text(entry.key)),
            matching: k(entry.value),
          ),
          findsOneWidget,
          reason: entry.key,
        );
      }
    },
  );

  rig.scene('look 61: a tapped waiting task opens with Go and Discard', (
    tester,
  ) async {
    await open(tester, 'Tasks');
    expect(k('admin-task-go-T-M-001'), findsNothing);
    expect(k('admin-task-discard-T-M-001'), findsNothing);
    await tester.tap(find.text(goTask));
    await tester.pumpAndSettle();
    final go = k('admin-task-go-T-M-001');
    final discard = k('admin-task-discard-T-M-001');
    expect(go.hitTestable(), findsOneWidget);
    expect(find.descendant(of: go, matching: find.text('Go')), findsOneWidget);
    expect(discard.hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: discard, matching: find.text('Discard')),
      findsOneWidget,
    );
    expect(
      k('admin-task-go-T-M-002'),
      findsNothing,
      reason: 'only the tapped one',
    );
  });
}

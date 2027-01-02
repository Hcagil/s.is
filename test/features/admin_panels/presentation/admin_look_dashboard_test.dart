import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart' show k;
import '../../../support/page_walk.dart' show loadAppFonts;
import 'admin_pc_words_test.dart' show base, dots;

Map<String, Object?> row(String id, String? parent, int depth, String who) => {
  'kind': parent == null ? 'session' : 'agent',
  'id': id,
  'parent': parent,
  'state': 'running',
  'depth': depth,
  'who': who,
  'doing': 'work',
  'model': 'm',
  'secs': 5,
  'project': 'p',
};

List<AdminItem> page() => [
  AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {
      'working': [
        row('s1', null, 0, 'A'),
        row('b1', 's1', 1, 'C'),
        row('a1', 's1', 1, 'B'),
      ],
      'sessions': [
        {
          'name': 'A',
          'ctx': 120,
          'counts': {'running': 1},
          'rows': [],
          'todo': [],
        },
      ],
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
    },
  ),
  AdminItem(id: 'pc', kind: 'pc', seq: 1, removed: false, fields: base()),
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

Finder cardOf(String key) =>
    find.ancestor(of: k(key), matching: find.byWidgetPredicate(isCard)).first;

bool green(Color c) => c.g > c.r && c.g > c.b;

void main() {
  setUpAll(loadAppFonts);
  final rig = QRig();
  setUp(rig.setUp);

  Future<void> open(WidgetTester t, {double height = 2400}) async {
    rig.load(page());
    await rig.open(t, size: Size(412, height));
    await rig.tapTab(t, 'Dashboard');
  }

  rig.scene('look 27: each group is in its own card, with its heading above', (
    tester,
  ) async {
    await open(tester);
    const groups = {
      'Running now': 'admin-dash-work-0',
      'AI usage limits': 'admin-dash-usage-five_hour',
      'Context size': 'admin-dash-ctx-A',
      'This PC': 'admin-pc-cpu-busy',
    };
    final Set<Rect> rects = {};
    Rect? prev;
    for (final entry in groups.entries) {
      final card = tester.getRect(cardOf(entry.value));
      final heading = tester.getRect(find.text(entry.key));
      expect(heading.bottom, lessThanOrEqualTo(card.top), reason: entry.key);
      rects.add(card);
      if (prev != null) {
        expect(card.top, greaterThanOrEqualTo(prev.bottom));
      }
      prev = card;
    }
    expect(rects, hasLength(4));
  });

  rig.scene('look 30: the round play signs are grey', (tester) async {
    await open(tester);
    final quiet = Theme.of(tester.element(k('admin-dash-work-0')))
        .colorScheme
        .onSurfaceVariant;
    for (var n = 0; n <= 2; n++) {
      final icon = find.descendant(
        of: k('admin-dash-work-$n'),
        matching: find.byType(Icon),
      );
      final color = tester.widget<Icon>(icon).color;
      expect(color?.toARGB32(), equals(quiet.toARGB32()));
    }
  });

  rig.scene('look 39: the green line is inside its card', (tester) async {
    await open(tester);
    final line = k('admin-work-line-a1');
    expect(line, findsOneWidget);
    final lineColor = tester.widget<ColoredBox>(line).color;
    expect(green(lineColor), isTrue);
    expect(k('admin-work-line-s1'), findsNothing);
    final card = tester.getRect(cardOf('admin-dash-work-2'));
    final r = tester.getRect(line);
    expect(r.left, greaterThanOrEqualTo(card.left));
    expect(r.right, lessThanOrEqualTo(card.right));
    expect(r.top, greaterThanOrEqualTo(card.top));
    expect(r.bottom, lessThanOrEqualTo(card.bottom));
    final shape =
        tester.widget<Material>(cardOf('admin-dash-work-2')).shape!
            as RoundedRectangleBorder;
    final outline = shape.getOuterPath(card);
    for (final corner in [
      r.topLeft + const Offset(0.5, 0.5),
      r.bottomLeft + const Offset(0.5, -0.5),
    ]) {
      expect(
        outline.contains(corner),
        isTrue,
        reason: 'not over the round corner',
      );
    }
  });

  rig.scene(
    'look 53: at the end stands This PC with its numbers and a green dot beside each heat',
    (tester) async {
      await open(tester, height: 700);
      expect(
        find.text('Network').hitTestable(),
        findsNothing,
        reason: 'setup: it stands at the end',
      );
      final list = find
          .descendant(of: k('admin-panel-3'), matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(
        find.text('Network'),
        200,
        scrollable: list,
      );
      await tester.pumpAndSettle();
      for (final text in [
        'This PC',
        'Processor',
        'Memory',
        'Graphics GTX 1070',
        'Disks',
        'Network',
      ]) {
        expect(find.text(text, skipOffstage: false), findsOneWidget);
      }
      for (final key in [
        'admin-pc-cpu-temp',
        'admin-pc-gpu0-temp',
        'admin-pc-disk0',
      ]) {
        final d = dots(tester, key);
        expect(d, hasLength(1), reason: key);
        expect(green(d.single), isTrue, reason: key);
        expect(
          find.descendant(of: k(key), matching: find.textContaining('°C')),
          findsOneWidget,
        );
      }
    },
  );
}

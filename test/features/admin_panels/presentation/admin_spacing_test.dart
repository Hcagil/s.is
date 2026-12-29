// Distances, raised groups and title weights per page kind, at 360 wide.
// Numbers are those of the approved Mock-M-00017 v2.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart';
import '../../../support/page_walk.dart' show loadAppFonts;
import '../../../support/talk_picker_host.dart' show talkBridge;
import 'admin_page_walk_test.dart' show data, tab;

final rig = QRig();
const size = Size(360, 2400);

Rect _rectOf(Element e) {
  final box = e.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

bool _isSurface(Widget w) {
  if (w is Material) {
    return w.shape is RoundedRectangleBorder && (w.color?.a ?? 0) > 0;
  }
  if (w is DecoratedBox && w.decoration is BoxDecoration) {
    final d = w.decoration as BoxDecoration;
    return d.borderRadius != null && (d.color != null || d.gradient != null);
  }
  return false;
}

bool _isRaised(Widget w) =>
    (w is Material && w.elevation > 0) ||
    (w is DecoratedBox &&
        ((w.decoration as BoxDecoration).boxShadow?.isNotEmpty ?? false));

/// The page's card surfaces from top to bottom (the bottom bar is left out).
List<(Rect, bool)> cards() {
  final found = <(Rect, bool)>[];
  for (final e in find.byWidgetPredicate(_isSurface).evaluate()) {
    final r = _rectOf(e);
    // 68 high at the foot of the screen is the bottom bar.
    if (r.width < 280 || r.top > size.height - 100) continue;
    found.add((r, _isRaised(e.widget)));
  }
  found.sort((a, b) => a.$1.top.compareTo(b.$1.top));
  return found;
}

/// Heights of the tappable rows that are at least 280 wide.
List<double> rowHeights() => [
  for (final e in find.byType(InkWell).evaluate())
    if (_rectOf(e).width >= 280) _rectOf(e).height,
];

/// The texts of title size (17) drawn with [weight].
Set<String> titles(FontWeight weight) => {
  for (final e in find.byType(RichText).evaluate())
    if ((e.widget as RichText).text.style?.fontSize == 17 &&
        (e.widget as RichText).text.style?.fontWeight == weight)
      (e.widget as RichText).text.toPlainText(),
};

/// Every text of weight 600, whatever its size.
Set<String> bold600() => {
  for (final e in find.byType(RichText).evaluate())
    if ((e.widget as RichText).text.style?.fontWeight == FontWeight.w600)
      (e.widget as RichText).text.toPlainText(),
};

Rect textRect(WidgetTester t, String text) =>
    t.getRect(find.textContaining(text, findRichText: true).first);

void main() {
  setUpAll(loadAppFonts);
  setUp(rig.setUp);

  rig.scene('spacing: Dashboard', (t) async {
    final d = data();
    final dash = d.indexWhere((i) => i.id == 'dashboard');
    d[dash].fields['working'] = [
      {'name': 'Helper desk', 'goal': 'g', 'about': 'a', 'state': 'running'},
    ];
    rig.load(d);
    await rig.open(t, size: size);
    await tab(t, 'Dashboard');
    final c = cards();
    expect(c, hasLength(4));
    for (final x in c) {
      expect(x.$1.left, closeTo(16, 0.5));
      expect(x.$1.right, closeTo(344, 0.5));
    }
    expect(rowHeights(), isNotEmpty);
    expect(rowHeights(), everyElement(greaterThanOrEqualTo(56.0)));
    expect(c.map((x) => x.$2).toList(), [true, false, false, false]);
    expect(bold600(), hasLength(1));
    expect(bold600().first, startsWith('Helper desk'));
    expect(titles(FontWeight.w400), contains('5-hour limit'));
    expect(titles(FontWeight.w700), isEmpty);
  });
  rig.scene('spacing: Dashboard headings', (t) async {
    final d = data();
    final dash = d.indexWhere((i) => i.id == 'dashboard');
    d[dash].fields['working'] = [
      {'name': 'Helper desk', 'goal': 'g', 'about': 'a', 'state': 'running'},
    ];
    rig.load(d);
    await rig.open(t, size: size);
    await tab(t, 'Dashboard');
    final c = cards();
    expect(c, hasLength(4));
    const headings = [
      'Running now',
      'AI usage limits',
      'Context size',
      'This PC',
    ];
    const under = [8, 8, 8, 4];
    const above = [0, 24, 24, 16];
    for (var i = 0; i < 4; i++) {
      final head = textRect(t, headings[i]);
      expect(head.left, closeTo(16, 0.5), reason: headings[i]);
      expect(
        c[i].$1.top - head.bottom,
        closeTo(under[i], 0.5),
        reason: 'under ${headings[i]}',
      );
      if (i > 0) {
        expect(
          head.top - c[i - 1].$1.bottom,
          closeTo(above[i], 0.5),
          reason: 'above ${headings[i]}',
        );
      }
    }
  });
  rig.scene('spacing: Questions', (t) async {
    rig.load(data());
    await rig.open(t, size: size); // Questions is the first page, no tab call
    final c = cards();
    expect(c.length, 2);
    expect(c[0].$1.left, 16);
    expect(c[0].$1.right, 344);
    expect(c[1].$1.left, 16);
    expect(c[1].$1.right, 344);
    expect(c[1].$1.top - c[0].$1.bottom, closeTo(16, 0.5));
    expect(rowHeights(), isNotEmpty);
    for (final h in rowHeights()) {
      expect(h, greaterThanOrEqualTo(56));
    }
    expect(c.map((e) => e.$2).toList(), [true, false]);
    expect(
      bold600(),
      equals({
        'text Q-1',
        'A long question that needs more than one line so we can see how it wraps on a narrow phone screen?',
      }),
    );
    expect(titles(FontWeight.w700), isEmpty);
  });

  rig.scene('spacing: Tasks', (t) async {
    final d = data();
    d.add(
      AdminItem(
        id: 't:T-S-001',
        kind: 'task',
        seq: 1,
        removed: false,
        fields: {'id': 'T-S-001', 'name': 'second task', 'change': 'x'},
      ),
    );
    rig.load(d);
    await rig.open(t, size: size);
    await tab(t, 'Tasks');
    final c = cards();
    expect(c.length, 2);
    expect(c[0].$1.left, 16);
    expect(c[0].$1.right, 344);
    expect(c[1].$1.left, 16);
    expect(c[1].$1.right, 344);
    expect(c[1].$1.top - c[0].$1.bottom, closeTo(16, 0.5));
    expect(rowHeights(), isNotEmpty);
    for (final h in rowHeights()) {
      expect(h, greaterThanOrEqualTo(56));
    }
    expect(c.map((e) => e.$2).toList(), [true, false]);
    expect(bold600(), isEmpty);
    expect(titles(FontWeight.w400), contains('second task'));
    expect(titles(FontWeight.w700), isEmpty);
  });
  rig.scene('spacing: Talk list', (t) async {
    final d = data();
    d.add(rig.convItem('c2')..fields['unread'] = true);
    rig.load(d);
    await rig.open(t, size: size);
    await tab(t, 'Talk');

    expect(cards().any((e) => e.$2), isFalse);
    expect(rowHeights(), hasLength(2));
    expect(rowHeights(), everyElement(greaterThanOrEqualTo(56.0)));

    for (final name in ['Topic c1', 'Topic c2']) {
      expect(textRect(t, name).left, closeTo(56.0, 0.5));
    }

    expect(titles(FontWeight.w700), unorderedEquals({'Topic c2'}));
    expect(titles(FontWeight.w400), contains('Topic c1'));
    expect(bold600(), isEmpty);
  });

  rig.scene('spacing: Cards', (t) async {
    rig.load(data());
    await rig.open(t, size: size);
    await tab(t, 'Cards');

    expect(cards().any((e) => e.$2), isFalse);
    expect(rowHeights(), isNotEmpty);
    expect(rowHeights(), everyElement(greaterThanOrEqualTo(56.0)));

    expect(textRect(t, 'C-1').left, closeTo(56.0, 0.5));

    expect(titles(FontWeight.w700), isEmpty);
    expect(bold600(), isEmpty);
  });
  testWidgets('spacing: Mocks', (t) async {
    final h = MockListHost();
    await h.openPanels(t);
    await h.addMocks(t, [
      mockItem('f1', 5, name: 'First mock', version: 3),
      mockItem('f2', 7, name: 'Second mock', version: 1, conv: 'c2'),
    ]);
    await h.computer(
      t,
      (seq) => [
        AdminItem(
          id: 'dashboard',
          kind: 'dashboard',
          seq: seq,
          removed: false,
          fields: {
            'bridge_uid': talkBridge,
            'working': [],
            'sessions': [],
            'mock_topics': {'5': 'chat', '7': 'groups'},
          },
        ),
      ],
    );
    t.view.physicalSize = size;
    await h.go(t);
    await h.openTab(t, 'Mock');
    final c = cards();
    expect(c.length, 2);
    for (final card in c) {
      expect(card.$1.left, closeTo(16, 0.5));
      expect(card.$1.right, closeTo(344, 0.5));
    }
    expect(c[1].$1.top - c[0].$1.bottom, closeTo(16, 0.5));
    final heights = rowHeights();
    expect(heights, isNotEmpty);
    for (final h in heights) {
      expect(h, greaterThanOrEqualTo(56));
    }
    expect(c.map((e) => e.$2).toList(), equals([true, false]));
    expect(bold600(), equals({'First mock', 'Second mock'}));
    expect(titles(FontWeight.w700), isEmpty);
    await h.close(t);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import 'l10n.dart';
import 'mock_list_host.dart';

/// One frame of the Mock tab.
class LeaveFrame {
  const LeaveFrame({
    required this.viewer,
    required this.y,
    required this.light,
    required this.below,
    required this.count,
  });
  final bool viewer; // the opened mock is still in the tree
  final double? y; // top of the leaving row, inside the tab; null: not there
  final double light; // 1 fully visible, 0 not visible
  final double? below; // top of the row below it, inside the tab
  final int? count; // the number on the chip
  @override
  String toString() =>
      '(viewer: $viewer, y: $y, light: $light, below: $below, count: $count)';
}

/// The page of the opened mock: its Close button.
final viewer = find.text(l10nEn.adminPreviewClose, skipOffstage: false);

/// How visible [f] is: its fades multiplied, up to the page it is on.
double lightOfShown(Finder f) {
  final found = f.evaluate();
  if (found.isEmpty) return 0;
  var light = 1.0;
  found.first.visitAncestorElements((e) {
    final w = e.widget;
    if (w.key == const ValueKey('admin-panel-5') || w is Scaffold) return false;
    if (w is FadeTransition) light *= w.opacity.value;
    if (w is Opacity) light *= w.opacity;
    return true;
  });
  return light;
}

double? _yInTab(Finder f) {
  if (f.evaluate().isEmpty) return null;
  final tab = k('admin-panel-5').evaluate();
  if (tab.isEmpty) return null;
  final box = f.evaluate().first.renderObject! as RenderBox;
  final tabBox = tab.first.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero, ancestor: tabBox).dy;
}

int? _count() {
  final matches = find
      .descendant(of: toCheck, matching: find.byType(Text), matchRoot: true)
      .evaluate();
  for (final m in matches) {
    final widget = m.widget;
    if (widget is Text && widget.data?.startsWith('To check · ') == true) {
      final numStr = widget.data!.substring('To check · '.length);
      return int.tryParse(numStr);
    }
  }
  return null;
}

LeaveFrame frameNow(String row, String below) => LeaveFrame(
  viewer: viewer.evaluate().isNotEmpty,
  y: _yInTab(mockRow(row)),
  light: lightOfShown(mockRow(row)),
  below: _yInTab(mockRow(below)),
  count: _count(),
);

/// The next [n] frames, 20 ms apart.
Future<List<LeaveFrame>> frames(
  WidgetTester t,
  String row,
  String below, {
  int n = 90,
}) async {
  final list = <LeaveFrame>[];
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await t.pump(const Duration(milliseconds: 20));
    list.add(frameNow(row, below));
  }
  return list;
}

/// The phone's "remove animations" is on.
void noAnimations(WidgetTester t) {
  t.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

/// The computer's approved list arrives; no frame is drawn yet. Row number 2: the first change from the computer.
Future<void> listArrives(
  WidgetTester t,
  MockListHost h,
  Object? approved,
) async {
  final d = h.dash(approved);
  h.repo.fetchQueue = [
    [
      deltaRow(
        2,
        2,
        cursor: 7,
        items: [
          AdminItem(
            id: d.id,
            kind: d.kind,
            seq: 2,
            removed: false,
            fields: d.fields,
          ),
        ],
      ),
    ],
  ];
  await t.runAsync(
    () => h.container.read(adminPanelsProvider.notifier).refresh(),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sis/features/admin_panels/presentation/admin_talk_view.dart';

import '../../../support/admin_questions_rig.dart';

/// Helper that returns the ids of the buttons that are currently
/// visible in the admin bottom bar, sorted from left to right.
List<int> barOrder(WidgetTester t) {
  final ids = <int>[];
  for (var i = 0; i <= 5; i++) {
    final key = ValueKey('admin-bar-$i');
    if (t.any(find.byKey(key))) {
      ids.add(i);
    }
  }
  ids.sort((a, b) {
    final aCenter = t.getCenter(find.byKey(ValueKey('admin-bar-$a')));
    final bCenter = t.getCenter(find.byKey(ValueKey('admin-bar-$b')));
    return aCenter.dx.compareTo(bCenter.dx);
  });
  return ids;
}

/// Reorders the button with [id] by dragging it horizontally by [dx].
/// The gesture is started on the button's center, held for [holdMs] ms
/// after the final move, and then released.
Future<void> reorder(
  WidgetTester t,
  int id,
  double dx, {
  int holdMs = 0,
}) async {
  final start = t.getCenter(find.byKey(ValueKey('admin-bar-$id')));
  final g = await t.startGesture(start);
  await t.pump(const Duration(milliseconds: 700));
  await g.moveBy(const Offset(40, 0));
  await t.pump(const Duration(milliseconds: 100));
  await g.moveBy(Offset(dx - 40, 0));
  await t.pump(const Duration(milliseconds: 100));
  if (holdMs > 0) {
    for (var i = 0; i < holdMs ~/ 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }
  await g.up();
  await t.pumpAndSettle();
}

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('[Q-M-00515] BAR 1: one row, at most 5 buttons visible', (
    tester,
  ) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    // All first five buttons should be visible
    for (var i = 0; i <= 4; i++) {
      final key = ValueKey('admin-bar-$i');
      expect(tester.getCenter(find.byKey(key)).dx, inInclusiveRange(0, 412));
      // the floating bar keeps room at both sides
      expect(tester.getSize(find.byKey(key)).width, closeTo(78, 1));
      expect(
        tester.getCenter(find.byKey(key)).dy,
        tester.getCenter(find.byKey(const ValueKey('admin-bar-0'))).dy,
      );
    }
    // The sixth button should not be visible
    final sixth = find.byKey(const ValueKey('admin-bar-5'));
    expect(tester.any(sixth), isFalse);
  });

  rig.scene('[Q-M-00515] BAR 2: swipe slides smoothly to the next buttons', (
    tester,
  ) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    final before = tester
        .getCenter(find.byKey(const ValueKey('admin-bar-0')))
        .dx;
    await tester.drag(
      find.byKey(const ValueKey('admin-bottom-bar')),
      const Offset(-60, 0),
    );
    await tester.pumpAndSettle();
    final after = tester
        .getCenter(find.byKey(const ValueKey('admin-bar-0')))
        .dx;
    expect(after, lessThan(before));
    expect(after, greaterThan(before - 90));
    expect(after, lessThan(before - 30));

    await tester.drag(
      find.byKey(const ValueKey('admin-bottom-bar')),
      const Offset(-400, 0),
    );
    await tester.pumpAndSettle();
    expect(tester.any(find.byKey(const ValueKey('admin-bar-5'))), isTrue);
    expect(
      tester.getCenter(find.byKey(const ValueKey('admin-bar-5'))).dx,
      lessThan(412),
    );
  });

  rig.scene('BAR 3: tap opens that panel', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    await tester.tap(find.byKey(const ValueKey('admin-bar-1')));
    await tester.pumpAndSettle();
    expect(find.byType(AdminTalkView), findsOneWidget);
  });

  rig.scene('BAR 4: long press and drag reorders', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    await reorder(tester, 1, 200);
    final order = barOrder(tester);
    expect(order.indexOf(1), greaterThan(order.indexOf(2)));
    expect(order, isNot([0, 1, 2, 3, 4]));
  });

  rig.scene('BAR 4: near the edge the row slides on', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    await reorder(tester, 1, 380, holdMs: 1500);
    expect(tester.any(find.byKey(const ValueKey('admin-bar-5'))), isTrue);
  });

  rig.scene('BAR 5: the order is kept after closing the app', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    await reorder(tester, 1, 200);
    final before = barOrder(tester);
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.restart(tester, size: const Size(412, 800));
    expect(barOrder(tester), before);
  });

  rig.scene('BAR 6: first start order', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    expect(barOrder(tester), [0, 1, 2, 3, 4]);
    await tester.drag(
      find.byKey(const ValueKey('admin-bottom-bar')),
      const Offset(-400, 0),
    );
    await tester.pumpAndSettle();
    expect(barOrder(tester), [1, 2, 3, 4, 5]);
  });

  rig.scene('BAR 7: a moved button keeps icon, name and number', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    final beforeIcon = tester
        .widget<Icon>(
          find
              .descendant(
                of: find.byKey(const ValueKey('admin-bar-2')),
                matching: find.byType(Icon),
              )
              .first,
        )
        .icon;
    final beforeText = find
        .descendant(
          of: find.byKey(const ValueKey('admin-bar-2')),
          matching: find.text('Questions'),
        )
        .first;
    final beforeBadge = find
        .descendant(
          of: find.byKey(const ValueKey('admin-bar-2')),
          matching: find.text('1'),
        )
        .first;
    await reorder(tester, 2, -200);
    final afterIcon = tester
        .widget<Icon>(
          find
              .descendant(
                of: find.byKey(const ValueKey('admin-bar-2')),
                matching: find.byType(Icon),
              )
              .first,
        )
        .icon;
    final afterText = find
        .descendant(
          of: find.byKey(const ValueKey('admin-bar-2')),
          matching: find.text('Questions'),
        )
        .first;
    final afterBadge = find
        .descendant(
          of: find.byKey(const ValueKey('admin-bar-2')),
          matching: find.text('1'),
        )
        .first;
    expect(afterIcon, beforeIcon);
    expect(beforeText, findsOneWidget);
    expect(beforeBadge, findsOneWidget);
    expect(afterText, findsOneWidget);
    expect(afterBadge, findsOneWidget);
  });

  rig.scene('BAR 8: the open panel\'s button stays marked', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    final iconBefore = tester
        .widget<Icon>(
          find
              .descendant(
                of: find.byKey(const ValueKey('admin-bar-1')),
                matching: find.byType(Icon),
              )
              .first,
        )
        .icon;
    await tester.tap(find.byKey(const ValueKey('admin-bar-1')));
    await tester.pumpAndSettle();
    final iconAfter = tester
        .widget<Icon>(
          find
              .descendant(
                of: find.byKey(const ValueKey('admin-bar-1')),
                matching: find.byType(Icon),
              )
              .first,
        )
        .icon;
    expect(iconAfter, isNot(equals(iconBefore)));
    await tester.drag(
      find.byKey(const ValueKey('admin-bottom-bar')),
      const Offset(-100, 0),
    );
    await tester.pumpAndSettle();
    final iconAfterDrag = tester
        .widget<Icon>(
          find
              .descendant(
                of: find.byKey(const ValueKey('admin-bar-1')),
                matching: find.byType(Icon),
              )
              .first,
        )
        .icon;
    expect(iconAfterDrag, equals(iconAfter));
  });
}

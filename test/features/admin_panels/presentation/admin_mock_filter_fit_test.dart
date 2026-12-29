import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_list_host.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final inter = FontLoader('Inter');
    for (final w in [400, 500, 600, 700]) {
      inter.addFont(
        File('assets/fonts/Inter-$w.ttf')
            .readAsBytes()
            .then(ByteData.sublistView),
      );
    }
    await inter.load();
  });

  Future<MockListHost> open(WidgetTester t, double scale) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final h = MockListHost();
    await h.openPanels(t);
    await h.openTab(t, 'Mock');
    return h;
  }

  Finder chip(String k) => find.byKey(ValueKey('admin-mock-filter-$k'));

  testWidgets('letters 0.85: all four filter buttons fit 360 wide', (t) async {
    final h = await open(t, 0.85);
    for (final k in ['open', 'changing', 'approved', 'all']) {
      expect(t.getRect(chip(k)).left, greaterThanOrEqualTo(0), reason: k);
      expect(t.getRect(chip(k)).right, lessThanOrEqualTo(360), reason: k);
      final row = find.ancestor(of: chip(k), matching: find.byType(Scrollable));
      expect(
        t.getRect(chip(k)).right,
        lessThanOrEqualTo(t.getRect(row.first).right),
        reason: '$k is not clipped by its row',
      );
    }
    await h.close(t);
  });

  testWidgets(
    'letters 1.0: the chosen chip is whole in view and the row swipes',
    (t) async {
      final h = await open(t, 1.0);
      const keys = ['open', 'changing', 'approved', 'all'];
      final chosen = keys
          .where((k) => (t.widget(chip(k)) as dynamic).selected == true)
          .toList();
      expect(chosen, hasLength(1));
      final row = find
          .ancestor(of: chip(chosen.single), matching: find.byType(Scrollable))
          .first;
      expect(
        t.getRect(chip(chosen.single)).left,
        greaterThanOrEqualTo(t.getRect(row).left),
      );
      expect(
        t.getRect(chip(chosen.single)).right,
        lessThanOrEqualTo(t.getRect(row).right),
      );
      expect(t.getRect(chip(chosen.single)).right, lessThanOrEqualTo(360));
      // the row swipes: from where it stands, a drag to the right brings the first chip whole in view
      await t.drag(chip('approved'), const Offset(200, 0));
      await t.pumpAndSettle();
      expect(
        t.getRect(chip('open')).left,
        greaterThanOrEqualTo(t.getRect(row).left),
      );
      await h.close(t);
    },
  );
}

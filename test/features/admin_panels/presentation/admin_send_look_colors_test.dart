import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

final rig = QRig();

BoxDecoration deco(WidgetTester t, String key) {
  return find
      .descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(DecoratedBox),
      )
      .evaluate()
      .map((e) => (e.widget as DecoratedBox).decoration)
      .whereType<BoxDecoration>()
      .first;
}

void main() {
  setUp(rig.setUp);

  for (final b in Brightness.values) {
    rig.scene('[Q-M-00490] list Send look ${b.name}', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = b;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      rig.brightness = b;

      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
        rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
      ]);
      await rig.open(tester);

      // check theme brightness
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('admin-send-sub-chat|s1'))),
        ).brightness,
        b,
      );

      final green = b == Brightness.light
          ? const Color(0xFF277A57)
          : const Color(0xFF71C6A0);

      // grey (nothing saved)
      expect(deco(tester, 'admin-send-sub-chat|s1').gradient, isNull);
      expect(
        deco(tester, 'admin-send-sub-chat|s1').color,
        isNot(equals(green)),
      );

      // main (some saved)
      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'a');
      await rig.tapBack(tester);
      expect(deco(tester, 'admin-send-sub-chat|s1').gradient, isNotNull);

      // green (all saved)
      await rig.openRow(tester, 'Q-2');
      await rig.pick(tester, 'a');
      await rig.tapBack(tester);
      expect(deco(tester, 'admin-send-sub-chat|s1').gradient, isNull);
      expect(deco(tester, 'admin-send-sub-chat|s1').color, equals(green));
    });

    rig.scene('[Q-M-00488] page Send look ${b.name}', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = b;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      rig.brightness = b;

      rig.load([
        rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
        rig.q('Q-2', topic: 'chat', sub: 's1', at: 2),
      ]);
      await rig.open(tester);
      await rig.openRow(tester, 'Q-1');

      // check theme brightness
      expect(
        Theme.of(tester.element(find.byKey(const ValueKey('admin-send'))))
            .brightness,
        b,
      );

      final green = b == Brightness.light
          ? const Color(0xFF277A57)
          : const Color(0xFF71C6A0);

      // grey (nothing saved)
      expect(deco(tester, 'admin-send').gradient, isNull);
      expect(deco(tester, 'admin-send').color, isNot(equals(green)));

      // main (some saved)
      await rig.pick(tester, 'a'); // moves to Q-2 page
      expect(deco(tester, 'admin-send').gradient, isNotNull);

      // green (all saved)
      await rig.pick(tester, 'a');
      expect(deco(tester, 'admin-send').gradient, isNull);
      expect(deco(tester, 'admin-send').color, equals(green));
    });
  }
}

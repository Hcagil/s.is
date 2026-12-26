import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_versions_rig.dart';
import '../../../support/question_links_reading.dart';

void main() {
  final cases = [
    ('the old card is in view', 0),
    ('the old card is out of view below', 1),
    ('the old card is out of view above', 2),
  ];

  for (final (description, caseIndex) in cases) {
    testWidgets(description, (WidgetTester t) async {
      final h = MockVersionsRig();
      final p = LinksReading(h.r);

      await h.start(t, 16, 23, 0);
      t.view.physicalSize = const Size(411, 891);
      await h.computer(t, [
        for (var n = 1; n < 40; n += 2) h.words(n + 100, 10, n),
        h.version(1),
        for (var n = 1; n < 40; n += 2) h.words(n + 200, 19, n),
      ]);

      // Scroll to the correct position
      if (caseIndex == 0) {
        // Scroll until the old card is fully visible
        for (var i = 0; i < 60; i++) {
          if (p.wholly(t, 'm-2')) break;
          await p.drag(t, 100);
        }
        expect(p.wholly(t, 'm-2'), isTrue);
      } else if (caseIndex == 1) {
        // Scroll until the old card is out of view below
        for (var i = 0; i < 60; i++) {
          if (!p.ids(t).contains('m-2') && p.topOf(t, 'm-103') != null) break;
          await p.drag(t, 100);
        }
        expect(p.ids(t), isNot(contains('m-2')));
      } else if (caseIndex == 2) {
        // Read a little higher up, so the page does not follow new messages
        await p.drag(t, 100);
        expect(p.ids(t), isNot(contains('m-2')));
      }

      final before = p.shown(t);
      h.at(16, 23, 17);
      await h.computer(t, [h.version(2)]);
      final after = p.shown(t);

      final now = {for (final (id, y) in after) id: y};
      final moved = {
        for (final (id, y) in before) id: (now[id] ?? double.infinity) - y,
      };
      expect(
        moved.values.every((d) => d.abs() <= 1),
        isTrue,
        reason: 'px moved: $moved',
      );

      if (caseIndex == 0) {
        expect(find.text('Replaced by a newer version'), findsOneWidget);
      }

      await h.close(t);
    });
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

final rig = QRig();

void main() {
  setUp(rig.setUp);

  rig.scene('the five names have one size', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(360, 800));

    final heights = <double>[];
    const names = ['Dashboard', 'Talk', 'Questions', 'Tasks', 'Cards'];
    for (var i = 0; i < 5; i++) {
      final rect = tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey('admin-bar-$i')),
          matching: find.text(names[i]),
        ),
      );
      heights.add(rect.height);
    }
    for (final h in heights) {
      expect(h, closeTo(heights.first, 0.5));
    }
  });

  rig.scene('the red number sits beside the icon, not over it', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(360, 800));

    final iconRect = tester.getRect(
      find
          .descendant(
            of: find.byKey(const ValueKey('admin-bar-2')),
            matching: find.byType(Icon),
          )
          .first,
    );
    final numberRect = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bar-2')),
        matching: find.text('1'),
      ),
    );

    expect(numberRect.center.dx, greaterThan(iconRect.center.dx));
    expect(numberRect.center.dy, lessThan(iconRect.center.dy));
  });

  rig.scene('sideways the bar stays in the screen', (tester) async {
    rig.load([rig.q('Q-9', at: 1)]);
    await rig.open(tester, size: const Size(640, 320));

    expect(tester.takeException(), isNull);

    final barRect = tester.getRect(
      find.byKey(const ValueKey('admin-bottom-bar')),
    );
    expect(barRect.left, greaterThanOrEqualTo(0));
    expect(barRect.right, lessThanOrEqualTo(640));
    expect(barRect.bottom, lessThanOrEqualTo(320));
  });
}

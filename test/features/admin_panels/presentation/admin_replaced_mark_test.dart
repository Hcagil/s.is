import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_versions_rig.dart';
import '../../../support/question_links_rig.dart';

void main() {
  setUpAll(loadAppFont);

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      'text size $scale: the replaced mark stands left of the time and the height stays',
      (t) async {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);

        final h = MockVersionsRig();
        await h.start(t, 16, 17, 46);
        t.view.physicalSize = const Size(360, 800);

        await h.computer(t, [
          h.words(1, 17, 0),
          h.version(1),
          h.words(3, 18, 0),
        ]);

        final bubble = byK('admin-msg-m-2');
        final before = t.getSize(bubble).height;

        h.at(16, 23, 17);
        await h.computer(t, [h.version(2)]);

        final mark = find.descendant(
          of: bubble,
          matching: find.text('Replaced by a newer version'),
        );
        final time = find.descendant(of: bubble, matching: find.text('17:46'));

        expect(mark, findsOneWidget);
        expect(time, findsOneWidget);
        expect(t.getSize(bubble).height, closeTo(before, 0.5));

        final b = t.getRect(bubble);
        final m = t.getRect(mark);
        final c = t.getRect(time);

        expect(m.right, lessThanOrEqualTo(c.left));
        expect((m.center.dy - c.center.dy).abs(), lessThan(4));
        expect(c.left - m.right, lessThan(16));
        expect(b.bottom - m.bottom, lessThan(30));

        double size(Finder f) => t.widget<Text>(f).style!.fontSize!;
        expect(size(mark), size(time));

        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }
}

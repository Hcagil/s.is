import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/page_walk.dart';

final r = LinksRig();
const a = 'Q-M-00001';
const b = 'Q-M-00002';

void main() {
  setUp(r.setUp);
  setUpAll(loadAppFonts);

  for (final w in [320.0, 360.0, 412.0]) {
    for (final s in [1.0, 1.3, 2.0]) {
      linksScene(r, 'page walk: number page ${w.toInt()} x$s', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = s;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);

        r.load([
          convOf('c1'),
          says('c1', 'm1', 'Please decide $b'),
          r.q.q(a, conv: 'c1', at: 3),
          r.q.q(b, at: 2),
        ]);
        await r.open(t, size: Size(w, 800));
        await r.talk(t, 'c1');
        await r.tapLink(t, b, within: 'admin-msg-m1');

        expect(
          find.textContaining('text $b'),
          findsWidgets,
          reason: 'the number page is open',
        );

        final faults = await pageFaults(
          t,
          contrast: false,
          allowKind: (text, style) => text == 'bold' && style.fontSize == 14,
          allowCut: (text, lines) => s == 2.0 || lines == 3,
        );
        expect(faults, isEmpty, reason: faults.join('\n'));
      });
    }
  }
}

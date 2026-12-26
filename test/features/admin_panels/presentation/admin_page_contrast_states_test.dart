import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart';
import 'admin_page_walk_test.dart' show rig;
import 'admin_page_walk_states_test.dart' show states;

void main() {
  setUp(rig.setUp);
  for (final e in states.entries) {
    for (final theme in Brightness.values) {
      rig.scene('page contrast state: ${e.key} ${theme.name}', (tester) async {
        rig.brightness = theme;
        rig.load(e.value.data());
        e.value.before?.call();
        await rig.open(
          tester,
          size: const Size(360, 800),
          locked: e.value.locked,
        );
        await e.value.go(tester);
        final faults = await pageFaults(
          tester,
          allowKind: (_, _) => true,
          allowCut: (_, _) => true,
        );
        final contrast = faults
            .where((f) => f.startsWith('contrast:'))
            .toList();
        expect(contrast, isEmpty, reason: contrast.join('\n'));
      });
    }
  }
}

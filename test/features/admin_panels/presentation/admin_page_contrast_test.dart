import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart';
import 'admin_page_walk_test.dart' show rig, pages, data;

void main() {
  setUp(rig.setUp);
  for (final page in pages.entries) {
    for (final theme in Brightness.values) {
      rig.scene('page contrast: ${page.key} ${theme.name}', (tester) async {
        rig.brightness = theme;
        rig.load(data());
        await rig.open(tester, size: const Size(360, 800));
        await page.value(tester);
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

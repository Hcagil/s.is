import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart';
import '../../../support/mock_list_host.dart';

Future<void> main() async {
  setUpAll(loadAppFonts);

  final pages = <String, Future<void> Function(WidgetTester t, MockListHost h)>{
    'Mocks to check': (t, h) async {
      await h.openTab(t, 'Mock');
      expect(mockRow('f1'), findsOneWidget);
    },
    'Mocks approved': (t, h) async {
      await h.openTab(t, 'Mock');
      await h.approvedOnComputer(t, [
        {'n': 7, 'v': 1},
      ]);
      await t.ensureVisible(approvedChip);
      await t.pump();
      await t.tap(approvedChip);
      await h.go(t);
      expect(mockRow('f2'), findsOneWidget);
    },
    'Mock preview': (t, h) async {
      await h.openTab(t, 'Mock');
      await h.openMock(t, 'f1');
      expect(find.byKey(const ValueKey('admin-preview-chat')), findsOneWidget);
    },
    'Talk inside a mock': (t, h) async {
      await h.openTab(t, 'Mock');
      await h.openMockChat(t, 'f1');
      // openMockChat already asserts arrival
    },
  };

  for (final name in pages.keys) {
    for (final w in [320.0, 360.0, 412.0]) {
      for (final s in [1.0, 1.3, 2.0]) {
        testWidgets('page walk mock: $name ${w.toInt()} x$s', (t) async {
          t.platformDispatcher.textScaleFactorTestValue = s;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);

          final h = MockListHost();
          await h.openPanels(t);
          await h.addMocks(t, [
            mockItem(
              'f1',
              5,
              name: 'A mock with a long name that goes on for a while',
              version: 3,
            ),
            mockItem('f2', 7, name: 'Other', version: 1),
          ]);
          t.view.physicalSize = Size(w, 800);
          await h.go(t);

          final page = pages[name]!;
          await page(t, h);

          final faults = await pageFaults(
            t,
            contrast: false,
            allowCut: (text, lines) =>
                s == 2.0 ||
                (name == 'Talk inside a mock' &&
                    ((lines == 1 && text.startsWith('About A mock with')) ||
                        (lines == 2 && text.startsWith('Mock-M-00005')))),
          );
          expect(faults, isEmpty, reason: faults.join('\n'));

          await h.close(t);
        });
      }
    }
  }
}

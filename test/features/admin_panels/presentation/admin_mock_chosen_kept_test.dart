import 'package:flutter_test/flutter_test.dart';

import '../../../support/l10n.dart';
import '../../../support/shown_ids.dart' as ids;
import '../../../support/mock_list_host.dart';

Finder label(Finder chip, String text) =>
    find.descendant(of: chip, matching: find.text(text), matchRoot: true);

/// Mock 5 "Tag back" (row f1), a day later mock 7 "Other" (row f2), and the Mock tab open.
Future<MockListHost> two(WidgetTester t) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
  h.now = h.now.add(const Duration(days: 1));
  await h.addMocks(t, [mockItem('f2', 7, name: 'Other', version: 1)]);
  await h.openTab(t, 'Mock');
  return h;
}

Future<void> press(WidgetTester t, MockListHost h, Finder f) async {
  await t.tap(f);
  await h.go(t);
}

/// Closes the opened mock.
Future<void> leave(WidgetTester t, MockListHost h) =>
    press(t, h, find.text(l10nEn.adminPreviewClose));

void main() {
  testWidgets('Approved stays chosen after another panel', (t) async {
    final h = await two(t);
    await h.approvedOnComputer(t, [
      {'n': 5, 'v': 3}
    ]); // mock f1 is now approved, f2 is not
    await press(t, h, approvedChip);
    expect(mockRow('f1'), findsOneWidget);
    expect(mockRow('f2'), findsNothing);
    for (final other in ['Questions', 'Dashboard']) {
      await h.openTab(t, other);
      expect(mockRow('f1'), findsNothing);
      await h.openTab(t, 'Mock');
      expect(mockRow('f1'), findsOneWidget);
      expect(mockRow('f2'), findsNothing);
    }
    await h.close(t);
  });
}

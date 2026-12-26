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
  if (f == toCheck || f == approvedChip) {
    await t.ensureVisible(f);
    await t.pump();
  }
  await t.tap(f);
  await h.go(t);
}

/// Closes the opened mock.
Future<void> leave(WidgetTester t, MockListHost h) =>
    press(t, h, find.text(l10nEn.adminPreviewClose));

void main() {
  // Test A
  testWidgets(
    '[m-3098] point 1: two chips, To check with its number and Approved; opens on To check',
    (t) async {
      final h = await two(t);
      expect(label(toCheck, ids.toCheck(2)), findsOneWidget);
      expect(label(approvedChip, 'Approved 0'), findsOneWidget);
      expect(mockRow('f1'), findsOneWidget);
      expect(mockRow('f2'), findsOneWidget);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsNothing);
      expect(mockRow('f2'), findsNothing);
      await h.close(t);
    },
  );

  // Test B
  testWidgets('point 2: To check lists what is not approved, newest first', (
    t,
  ) async {
    final h = await two(t);
    expect(
      t.getTopLeft(mockRow('f2')).dy,
      lessThan(t.getTopLeft(mockRow('f1')).dy),
    );
    await h.close(t);
  });

  // Test C
  testWidgets('point 3: Approved lists only the approved, newest first', (
    t,
  ) async {
    final h = await two(t);
    h.now = h.now.add(const Duration(days: 1));
    await h.addMocks(t, [mockItem('f3', 9, name: 'Third', version: 1)]);
    await h.approvedOnComputer(t, [
      {'n': 5, 'v': 3},
      {'n': 7, 'v': 1},
    ]);
    expect(mockRow('f3'), findsOneWidget);
    expect(mockRow('f1'), findsNothing);
    expect(mockRow('f2'), findsNothing);
    expect(label(toCheck, ids.toCheck(1)), findsOneWidget);
    await press(t, h, approvedChip);
    expect(mockRow('f3'), findsNothing);
    expect(
      t.getTopLeft(mockRow('f2')).dy,
      lessThan(t.getTopLeft(mockRow('f1')).dy),
    );
    await h.close(t);
  });

  // Test D
  testWidgets('point 4: a tap opens a mock in both lists', (t) async {
    final h = await two(t);
    await h.approvedOnComputer(t, [
      {'n': 5, 'v': 3},
    ]);
    await h.openMock(t, 'f2');
    expect(find.textContaining('view http'), findsOneWidget);
    await leave(t, h);
    await press(t, h, approvedChip);
    await h.openMock(t, 'f1');
    expect(find.textContaining('view http'), findsOneWidget);
    await leave(t, h);
    await h.close(t);
  });

  // Test E
  testWidgets('point 4: a long press deletes in both lists', (t) async {
    final h = await two(t);
    await h.approvedOnComputer(t, [
      {'n': 5, 'v': 3},
    ]);
    await t.longPress(mockRow('f2'));
    await h.go(t);
    await h.tap(t, 'admin-mock-delete');
    expect(mockRow('f2'), findsNothing);
    await press(t, h, approvedChip);
    expect(mockRow('f1'), findsOneWidget);
    await t.longPress(mockRow('f1'));
    await h.go(t);
    await h.tap(t, 'admin-mock-delete');
    expect(mockRow('f1'), findsNothing);
    await h.close(t);
  });

  // Test F
  testWidgets('[m-3098] point 7: the empty lists say so', (t) async {
    final h = MockListHost();
    await h.openPanels(t);
    await h.openTab(t, 'Mock');
    expect(label(toCheck, ids.toCheck(0)), findsOneWidget);
    await press(t, h, toCheck);
    expect(find.text('Nothing to check'), findsOneWidget);
    expect(find.text('No mocks yet'), findsNothing);
    await press(t, h, approvedChip);
    expect(find.text('No approved mocks yet'), findsOneWidget);
    expect(find.text('Nothing to check'), findsNothing);
    await h.close(t);
  });
}

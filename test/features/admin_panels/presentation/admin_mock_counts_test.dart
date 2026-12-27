import 'package:flutter_test/flutter_test.dart';

import '../../../support/l10n.dart';
import '../../../support/shown_ids.dart' as ids;
import '../../../support/mock_list_host.dart';

Future<void> press(WidgetTester t, MockListHost h, Finder f) async {
  if (f == toCheck || f == approvedChip) {
    await t.ensureVisible(f);
    await t.pump();
  }
  await t.tap(f);
  await h.go(t);
}

/// Opens the mock and closes it; with [approve] Approve closes it by itself.
Future<void> look(
  WidgetTester t,
  MockListHost h,
  String id, {
  bool approve = false,
}) async {
  await h.openMock(t, id);
  if (!approve) return press(t, h, find.text(l10nEn.adminPreviewClose));
  await h.tap(t, 'admin-preview-approve');
  await h.go(t);
  expect(
    find.textContaining('view http'),
    findsNothing,
    reason: 'the mock closes by itself',
  );
}

/// The chip, the rows and the red number, all at once.
void agree(List<String> rows, {required int red}) {
  expect(
    find.descendant(
      of: toCheck,
      matching: find.text(ids.toCheck(rows.length)),
      matchRoot: true,
    ),
    findsOneWidget,
    reason: 'the number on the chip',
  );
  for (final id in ['f1', 'f2', 'f3', 'f4']) {
    expect(mockRow(id), rows.contains(id) ? findsOneWidget : findsNothing);
  }
  expect(
    red == 0 ? anyRedNumber() : redNumber(red),
    red == 0 ? findsNothing : findsOneWidget,
    reason: 'the red number',
  );
}

void main() {
  // Test A
  testWidgets(
    'point 8: chip, rows and red number in all four states (opened or not, approved or not)',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.addMocks(t, [
        for (var i = 1; i <= 4; i++) mockItem('f$i', i, version: 1),
      ]);
      await h.openTab(t, 'Mock');
      agree(['f1', 'f2', 'f3', 'f4'], red: 4);
      await look(t, h, 'f1');
      agree(['f1', 'f2', 'f3', 'f4'], red: 3);
      await h.approvedOnComputer(t, [
        {'n': 2, 'v': 1},
      ]);
      agree(['f1', 'f3', 'f4'], red: 2);
      await look(t, h, 'f3', approve: true);
      agree(['f1', 'f4'], red: 1);
      await h.approvedOnComputer(t, [
        for (final n in [1, 2, 4]) {'n': n, 'v': 1},
      ]);
      agree([], red: 0);
      await h.close(t);
    },
  );

  // Test B
  testWidgets('point 8: a new version of an approved mock counts again', (
    t,
  ) async {
    final h = MockListHost();
    await h.openPanels(t);
    await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
    await h.openTab(t, 'Mock');
    await h.approvedOnComputer(t, [
      {'n': 5, 'v': 3},
    ]);
    agree([], red: 0);
    await h.addMocks(t, [mockItem('f2', 5, version: 4)]);
    agree(['f2'], red: 1);
    await h.close(t);
  });

  // Test C
  testWidgets(
    'point 11: approved while the app was closed: in Approved at the next start',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
      await h.openTab(t, 'Mock');
      agree(['f1'], red: 1);
      await h.close(t);

      final again = MockListHost(store: h.store, root: h.root);
      again.startWith([
        {'n': 5, 'v': 3},
      ]);
      await again.openPanels(t);
      await again.openTab(t, 'Mock');
      await press(t, again, toCheck);
      agree([], red: 0);
      await press(t, again, approvedChip);
      expect(mockRow('f1'), findsOneWidget);
      await again.close(t);
    },
  );

  // Test D
  testWidgets('its own approval stays after a restart', (t) async {
    final h = MockListHost();
    await h.openPanels(t);
    await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
    await h.openTab(t, 'Mock');
    await look(t, h, 'f1', approve: true);
    await h.close(t);

    final again = MockListHost(store: h.store, root: h.root);
    await again.openPanels(t);
    await again.openTab(t, 'Mock');
    await press(t, again, toCheck);
    expect(mockRow('f1'), findsNothing);
    await press(t, again, approvedChip);
    expect(mockRow('f1'), findsOneWidget);
    await again.close(t);
  });
}

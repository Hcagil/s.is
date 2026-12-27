import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_list_host.dart';

import 'package:sis/features/admin_panels/domain/admin_item.dart';

/// The Mock tab open with [mocks].
Future<MockListHost> withMocks(WidgetTester t, List<AdminItem> mocks) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, mocks);
  await h.openTab(t, 'Mock');
  return h;
}

Future<void> press(WidgetTester t, MockListHost h, Finder f) async {
  await showChip(t, f);
  await t.tap(f);
  await h.go(t);
}

/// The mock closed by itself after Approve, and its row has left the list.
Future<void> closedItself(WidgetTester t, MockListHost h) async {
  await h.go(t);
  expect(
    find.textContaining('view http'),
    findsNothing,
    reason: 'the mock closes by itself',
  );
}

void main() {
  // Test A
  for (final (listed, approved) in [(3, true), (4, true), (2, false)]) {
    testWidgets(
      'version 3 on the phone, $listed approved on the computer: ${approved ? 'approved' : 'to check'}',
      (t) async {
        final h = await withMocks(t, [mockItem('f1', 5, version: 3)]);
        await h.approvedOnComputer(t, [
          {'n': 5, 'v': listed},
        ]);
        expect(mockRow('f1'), approved ? findsNothing : findsOneWidget);
        await press(t, h, approvedChip);
        expect(mockRow('f1'), approved ? findsOneWidget : findsNothing);
        await h.close(t);
      },
    );
  }

  // Test B
  testWidgets(
    'point 6: a new version of an approved mock comes back to To check',
    (t) async {
      final h = await withMocks(t, [mockItem('f1', 5, version: 3)]);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      expect(mockRow('f1'), findsNothing);
      await h.addMocks(t, [mockItem('f2', 5, version: 4)]);
      expect(mockRow('f2'), findsOneWidget);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsNothing);
      expect(mockRow('f2'), findsNothing);
      await h.close(t);
    },
  );

  // Test C
  testWidgets('point 6: the same after its own Approve button', (t) async {
    final h = await withMocks(t, [mockItem('f1', 5, version: 3)]);
    await h.openMock(t, 'f1');
    await h.tap(t, 'admin-preview-approve');
    await closedItself(t, h);
    expect(mockRow('f1'), findsNothing);
    await h.addMocks(t, [mockItem('f2', 5, version: 4)]);
    expect(mockRow('f2'), findsOneWidget);
    await h.close(t);
  });

  // Test D
  testWidgets(
    'a mock without a version is approved when its number is on the list at all',
    (t) async {
      final h = await withMocks(t, [mockItem('f1', 5)]);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 1},
      ]);
      expect(mockRow('f1'), findsNothing);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsOneWidget);
      await h.close(t);
    },
  );

  testWidgets(
    'approved without a version, then version 2 comes: back in To check',
    (t) async {
      final h = await withMocks(t, [mockItem('f1', 5)]);
      await h.openMock(t, 'f1');
      await h.tap(t, 'admin-preview-approve');
      await closedItself(t, h);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 1},
      ]);
      expect(mockRow('f1'), findsNothing);
      await h.addMocks(t, [mockItem('f2', 5, version: 2)]);
      expect(mockRow('f2'), findsOneWidget);
      await h.close(t);
    },
  );

  testWidgets(
    'a mock without a version, not on the list: its own button approves it',
    (t) async {
      final h = await withMocks(t, [mockItem('f1', 5)]);
      await h.approvedOnComputer(t, [
        {'n': 7, 'v': 1},
      ]);
      expect(mockRow('f1'), findsOneWidget);
      await h.openMock(t, 'f1');
      await h.tap(t, 'admin-preview-approve');
      await closedItself(t, h);
      expect(mockRow('f1'), findsNothing);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsOneWidget);
      await h.close(t);
    },
  );

  // Test E
  for (final MapEntry(key: name, value: list) in <String, Object?>{
    'absent': null,
    'empty': <Object?>[],
    'not a list': 'x',
    'all damaged': <Object?>[
      null,
      5,
      'x',
      {'n': 5},
      {'v': 3},
      {'n': '5', 'v': 3},
      {'n': 5, 'v': '3'},
    ],
  }.entries) {
    testWidgets('the approved list is $name: the mock stays in To check', (
      t,
    ) async {
      final h = await withMocks(t, [mockItem('f1', 5, version: 3)]);
      await h.approvedOnComputer(t, list);
      expect(mockRow('f1'), findsOneWidget);
      expect(t.takeException(), isNull);
      await h.close(t);
    });
  }

  // Test F
  testWidgets('a damaged element beside a good one: the good one counts', (
    t,
  ) async {
    final h = await withMocks(t, [mockItem('f1', 5, version: 3)]);
    await h.approvedOnComputer(t, [
      null,
      'x',
      {'n': 7},
      {'n': 5, 'v': 3},
    ]);
    expect(mockRow('f1'), findsNothing);
    await h.close(t);
  });

  // Test G
  testWidgets(
    'point 11: the list arrives while the tab is open: only that row moves, without a tap',
    (t) async {
      final h = await withMocks(t, [
        mockItem('f1', 5, version: 3),
        mockItem('f2', 7, version: 1),
      ]);
      await h.openTab(t, 'Mock');
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      expect(mockRow('f1'), findsNothing);
      expect(mockRow('f2'), findsOneWidget);
      await h.close(t);
    },
  );

  // Test H
  testWidgets(
    'point 6: approved again at the new version: gone from To check',
    (t) async {
      final h = await withMocks(t, [mockItem('f1', 5, version: 3)]);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      await h.addMocks(t, [mockItem('f2', 5, version: 4)]);
      expect(mockRow('f2'), findsOneWidget);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 4},
      ]);
      expect(mockRow('f2'), findsNothing);
      await h.close(t);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/l10n.dart';
import '../../../support/shown_ids.dart' as ids;
import '../../../support/mock_list_host.dart';

Finder label(Finder chip, String text) =>
    find.descendant(of: chip, matching: find.text(text), matchRoot: true);

/// Mock 5 "Tag back" v3 (row f1) and mock 7 "Other" v1 (row f2), the Mock tab open.
Future<MockListHost> two(WidgetTester t) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [
    mockItem('f1', 5, version: 3),
    mockItem('f2', 7, name: 'Other', version: 1),
  ]);
  await h.openTab(t, 'Mock');
  return h;
}

Future<void> press(WidgetTester t, MockListHost h, Finder f) async {
  await showChip(t, f);
  await t.tap(f);
  await h.go(t);
}

/// Closes the opened mock.
Future<void> leave(WidgetTester t, MockListHost h) =>
    press(t, h, find.text(l10nEn.adminPreviewClose));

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
  testWidgets(
    'point 5: Approve in the mock moves it at once, the number goes down by 1',
    (t) async {
      final h = await two(t);
      await h.openMock(t, 'f1');
      await h.tap(t, 'admin-preview-approve');
      await closedItself(t, h);
      expect(label(toCheck, ids.toCheck(1)), findsOneWidget);
      expect(mockRow('f1'), findsNothing);
      expect(mockRow('f2'), findsOneWidget);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsOneWidget);
      await h.close(t);
    },
  );

  // Test B. Point 25 of the approved list (Mock-M-00015); before: the mock
  // stayed open with a notice.
  testWidgets(
    'look 25: when sending fails the mock closes, the row stays in To check with Not sent and Resend',
    (t) async {
      final h = await two(t);
      await h.openMock(t, 'f1');
      h.repo.sendResult = const Err(NetworkFailure('x'));
      await h.tap(t, 'admin-preview-approve');
      await closedItself(t, h);
      expect(label(toCheck, ids.toCheck(2)), findsOneWidget);
      expect(mockRow('f1'), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.text('Resend'), findsOneWidget);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsNothing);
      await h.close(t);
    },
  );

  // Test C
  testWidgets(
    'point 12: approved by the button and in writing: once in Approved, no button',
    (t) async {
      final h = await two(t);
      await h.openMock(t, 'f1');
      await h.tap(t, 'admin-preview-approve');
      await closedItself(t, h);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      await press(t, h, approvedChip);
      expect(mockRow('f1'), findsOneWidget);
      await h.openMock(t, 'f1');
      expect(k('admin-preview-approved'), findsOneWidget);
      expect(k('admin-preview-approve'), findsNothing);
      await leave(t, h);
      await h.close(t);
    },
  );

  // Test D
  testWidgets(
    'point 12: approved only in writing: the mock shows Approved, no button',
    (t) async {
      final h = await two(t);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      await press(t, h, approvedChip);
      await h.openMock(t, 'f1');
      expect(k('admin-preview-approved'), findsOneWidget);
      expect(k('admin-preview-approve'), findsNothing);
      await leave(t, h);
      await h.close(t);
    },
  );

  // Test E
  testWidgets(
    'nothing extra: no sorting, search or swipe, and one tap on Approved takes nothing back',
    (t) async {
      final h = await two(t);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      await press(t, h, approvedChip);
      final tab = k('admin-panel-5');
      expect(tab, findsOneWidget);
      for (final f in [
        find.byType(TextField),
        find.byType(Dismissible),
        find.byIcon(Icons.search),
        find.byIcon(Icons.sort),
      ]) {
        expect(find.descendant(of: tab, matching: f), findsNothing);
      }
      await t.drag(mockRow('f1'), const Offset(-300, 0));
      await h.go(t);
      expect(mockRow('f1'), findsOneWidget);
      await h.openMock(t, 'f1');
      await t.tap(k('admin-preview-approved'));
      await h.go(t);
      expect(k('admin-mock-take-back'), findsOneWidget, reason: 'it only asks');
      await t.binding.handlePopRoute();
      await h.go(t);
      expect(k('admin-mock-take-back'), findsNothing);
      expect(k('admin-preview-approved'), findsOneWidget);
      expect(h.repo.sent.where((m) => m['kind'] == 'talk'), isEmpty);
      await leave(t, h);
      expect(mockRow('f1'), findsOneWidget);
      await h.close(t);
    },
  );

  // Test F
  testWidgets(
    'point 4d: the mock card in Talk says Approved when it is approved, and stays a button',
    (t) async {
      final h = await two(t);
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      List<String?> texts() => [
        for (final e
            in find
                .descendant(
                  of: k('admin-mock-row-f1'),
                  matching: find.byType(Text),
                )
                .evaluate())
          (e.widget as Text).data,
      ];
      final before = texts();
      expect(before, isNotEmpty);
      expect(k('admin-mock-open-f1'), findsOneWidget);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      expect(before, isNot(contains(l10nEn.adminMockApproved)));
      expect(texts(), contains(l10nEn.adminMockApproved));
      expect(texts(), containsAll(before));
      expect(k('admin-mock-open-f1'), findsOneWidget);
      await h.close(t);
    },
  );
}

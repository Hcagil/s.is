import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/l10n.dart';
import '../../../support/shown_ids.dart' as ids;
import '../../../support/mock_leave_frames.dart';
import '../../../support/mock_list_host.dart';

/// Mock 5 (row f1) above mock 7 (row f2), the Mock tab open.
Future<MockListHost> two(WidgetTester t) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f2', 7, name: 'Other', version: 1)]);
  h.now = h.now.add(const Duration(days: 1));
  await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
  await h.openTab(t, 'Mock');
  return h;
}

int approvals(MockListHost h) =>
    h.repo.sent.where((m) => '${m['text']}'.startsWith('Approved')).length;

/// 200 mocks in To check, the Mock tab open.
Future<MockListHost> many(WidgetTester t) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [
    for (var i = 1; i <= 200; i++)
      mockItem('f${'$i'.padLeft(3, '0')}', i, name: 'Mock $i', version: 1),
  ]);
  await h.go(t, 40);
  await h.openTab(t, 'Mock');
  return h;
}

void main() {
  testWidgets(
    'points 6, 7: the computer approves the mock I am looking at: it stays open and says Approved',
    (WidgetTester t) async {
      final h = await two(t);
      await h.openMock(t, 'f1');
      await listArrives(t, h, [
        {'n': 5, 'v': 3},
      ]);
      await h.go(t, 60);
      expect(viewer, findsOneWidget);
      expect(k('admin-preview-approved'), findsOneWidget);
      expect(k('admin-preview-approve'), findsNothing);
      await t.tap(find.text(l10nEn.adminPreviewClose));
      await h.go(t, 40);
      expect(viewer, findsNothing);
      expect(mockRow('f1'), findsNothing);
      expect(mockRow('f2'), findsOneWidget);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'point 7: a mock that is already approved has no Approve button and does not close by itself',
    (WidgetTester t) async {
      final h = await two(t);
      await h.approvedOnComputer(t, [
        {'n': 5, 'v': 3},
      ]);
      await t.ensureVisible(approvedChip);
      await t.pump();
      await t.tap(approvedChip);
      await h.go(t);
      await h.openMock(t, 'f1');
      expect(k('admin-preview-approve'), findsNothing);
      await h.go(t, 100);
      expect(viewer, findsOneWidget);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  for (final how in ['Close', 'the phone back']) {
    testWidgets(
      'Q-M-00718: $how from the Mock tab stays on the Mock tab, nothing is approved',
      (WidgetTester t) async {
        final h = await two(t);
        await h.openMock(t, 'f1');
        if (how == 'Close') {
          await t.tap(find.text(l10nEn.adminPreviewClose));
        } else {
          await t.binding.handlePopRoute();
        }
        final fs = await frames(t, 'f1', 'f2');
        final after = fs.skipWhile((f) => f.viewer).toList();
        expect(after, isNotEmpty, reason: 'the mock closes');
        expect(k('admin-panel-5'), findsOneWidget);
        for (final f in after) {
          expect(f.count, 2);
          expect(f.light, 1);
        }
        expect(after.map((f) => f.y).toSet(), hasLength(1));
        expect(approvals(h), 0);
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }

  for (final wait in [0, 40, 120, 240]) {
    testWidgets(
      'point 9: a second tap on Approve $wait ms after the first: one approval, one close',
      (WidgetTester t) async {
        final h = await two(t);
        await h.openMock(t, 'f1');
        final spot = t.getCenter(k('admin-preview-approve'));
        await t.tapAt(spot);
        if (wait > 0) await t.pump(Duration(milliseconds: wait));
        await t.tapAt(spot);
        await h.go(t, 40);
        expect(approvals(h), 1);
        expect(viewer, findsNothing);
        expect(
          k('admin-panel-5'),
          findsOneWidget,
          reason: 'the page under it stays',
        );
        expect(
          find.descendant(
            of: toCheck,
            matching: find.text(ids.toCheck(1)),
            matchRoot: true,
          ),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }

  testWidgets(
    '200 mocks: the computer approves one that is off screen: the number drops, what I see does not move',
    (WidgetTester t) async {
      final h = await many(t);
      expect(
        mockRow('f200').hitTestable(),
        findsNothing,
        reason: 'setup: off screen',
      );
      expect(mockRow('f005'), findsOneWidget, reason: 'setup: on screen');
      await listArrives(t, h, [
        {'n': 200, 'v': 1},
      ]);
      final fs = await frames(t, 'f200', 'f005');
      expect(fs.map((f) => f.below).toSet(), hasLength(1));
      expect(fs.last.count, 199);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    '200 mocks: Approve far down the list: the list stays where it was, only that row leaves',
    (WidgetTester t) async {
      final h = await many(t);
      final list = find
          .descendant(of: k('admin-panel-5'), matching: find.byType(Scrollable))
          .last;
      for (var i = 0; i < 10; i++) {
        await t.drag(list, const Offset(0, -500));
        await h.go(t, 4);
      }
      // The rows in view, from top to bottom.
      final rows = [
        for (var i = 1; i <= 200; i++)
          if (mockRow('f${'$i'.padLeft(3, '0')}')
              .hitTestable()
              .evaluate()
              .isNotEmpty)
            'f${'$i'.padLeft(3, '0')}',
      ];
      double top(String id) => t.getTopLeft(mockRow(id)).dy;
      rows.sort((a, b) => top(a).compareTo(top(b)));
      expect(rows.length, greaterThan(5), reason: 'setup');
      final [above, gone, below] = rows.sublist(2, 5);
      final aboveY = t.getTopLeft(mockRow(above)).dy;
      final goneY = t.getTopLeft(mockRow(gone)).dy;
      await h.openMock(t, gone);
      await t.tap(k('admin-preview-approve'));
      await h.go(t, 40);
      expect(viewer, findsNothing);
      expect(mockRow(gone), findsNothing);
      expect(t.getTopLeft(mockRow(above)).dy, closeTo(aboveY, 0.5));
      expect(t.getTopLeft(mockRow(below)).dy, closeTo(goneY, 0.5));
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );
}

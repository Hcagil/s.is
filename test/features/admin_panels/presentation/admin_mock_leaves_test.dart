import 'package:flutter_test/flutter_test.dart';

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
  expect(
    t.getTopLeft(mockRow('f1')).dy,
    lessThan(t.getTopLeft(mockRow('f2')).dy),
    reason: 'setup',
  );
  return h;
}

void expectLeaves(List<LeaveFrame> fs) {
  // first frame
  expect(fs.first.y, isNotNull, reason: 'the row is still there at first');
  expect(fs.first.light, greaterThan(0.9));
  expect(fs.first.count, 2);

  final there = fs.takeWhile((f) => f.y != null).toList();
  final gone = fs.skip(there.length).toList();
  expect(gone, isNotEmpty, reason: 'the row leaves');

  // monotonicity
  for (var i = 1; i < there.length; i++) {
    final prev = there[i - 1];
    final cur = there[i];
    expect(cur.y, lessThanOrEqualTo(prev.y! + 0.01));
    expect(cur.light, lessThanOrEqualTo(prev.light + 0.01));
    expect(cur.below, lessThanOrEqualTo(prev.below! + 0.01));
  }

  // sliding up
  final ySet = there.map((f) => f.y!.round()).toSet();
  expect(ySet.length, greaterThan(4), reason: 'it slides up');
  final belowSet = there.map((f) => f.below!.round()).toSet();
  expect(
    belowSet.length,
    greaterThan(4),
    reason: 'the gap closes step by step',
  );

  // fade
  expect(there.last.light, lessThan(0.5), reason: 'it fades');

  // counts
  for (final f in there) {
    expect(f.count, 2, reason: 'the number waits for the row');
  }
  for (final f in gone) {
    expect(f.y, isNull);
    expect(f.below, closeTo(fs.first.y!, 1));
  }
  expect(gone.length, greaterThan(1));
  for (final f in gone.skip(1)) {
    expect(f.count, 1);
  }
}

void main() {
  testWidgets(
    'points 1, 3: Approve closes the mock; its row stays a moment, slides up and fades, then the number drops',
    (WidgetTester t) async {
      final h = await two(t);
      await h.openMock(t, 'f1');
      await t.tap(k('admin-preview-approve'));
      final fs = await frames(t, 'f1', 'f2');
      final after = fs.skipWhile((f) => f.viewer).toList();
      expect(after, isNotEmpty, reason: 'the mock closes by itself');
      expect(after.any((f) => f.viewer), isFalse);
      expectLeaves(after);
      expect(k('admin-panel-5'), findsOneWidget);
      await t.ensureVisible(approvedChip);
      await t.pump();
      await t.tap(approvedChip);
      await h.go(t);
      expect(mockRow('f1'), findsOneWidget);
      expect(mockRow('f2'), findsNothing);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'point 5: with "remove animations" the row is gone as soon as the mock is closed, nothing moves',
    (WidgetTester t) async {
      noAnimations(t);
      final h = await two(t);
      await h.openMock(t, 'f1');
      await t.tap(k('admin-preview-approve'));
      final fs = await frames(t, 'f1', 'f2');
      final after = fs.skipWhile((f) => f.viewer).toList();
      expect(after, isNotEmpty, reason: 'the mock closes by itself');
      for (final f in after) {
        expect(f.y, isNull);
        expect(f.count, 1);
      }
      expect(after.map((f) => f.below).toSet(), hasLength(1));
      for (final f in fs.where((f) => f.y != null)) {
        expect(f.light, 1);
      }
      expect(k('admin-panel-5'), findsOneWidget);
      await t.ensureVisible(approvedChip);
      await t.pump();
      await t.tap(approvedChip);
      await h.go(t);
      expect(mockRow('f1'), findsOneWidget);
      expect(mockRow('f2'), findsNothing);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'point 6: an approval from the computer while the list is on screen: the row leaves the same way, nothing opens or closes',
    (WidgetTester t) async {
      final h = await two(t);
      await listArrives(t, h, [
        {'n': 5, 'v': 3},
      ]);
      final fs = await frames(t, 'f1', 'f2');
      expect(fs.any((f) => f.viewer), isFalse);
      expectLeaves(fs);
      expect(k('admin-panel-5'), findsOneWidget);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'points 5, 6: an approval from the computer with "remove animations": gone at once',
    (WidgetTester t) async {
      noAnimations(t);
      final h = await two(t);
      await listArrives(t, h, [
        {'n': 5, 'v': 3},
      ]);
      final fs = await frames(t, 'f1', 'f2');
      final gone = fs.skipWhile((f) => f.y != null).toList();
      expect(gone, isNotEmpty);
      expect(
        fs.length - gone.length,
        lessThanOrEqualTo(1),
        reason: 'no movement',
      );
      for (final f in gone) {
        expect(f.count, 1);
      }
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_leave_frames.dart' show viewer;
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

const taken = 'Approval taken back: Mock-M-00005 version 3';

/// Mock 5 is approved by the computer; the Approved list is open.
Future<TakeBackHost> approvedList(WidgetTester t) async {
  final h = TakeBackHost();
  await h.start(t);
  await h.dashboard(t, approved: listed([(5, 3)]));
  await h.press(t, approvedChip);
  expect(mockRow('f1'), findsOneWidget, reason: 'setup');
  return h;
}

/// The sheet is gone, the bar says it, nothing more is asked.
void expectTakenBack(TakeBackHost h) {
  expect(takeBackItem, findsNothing);
  expect(find.byType(Dialog), findsNothing);
  expect(barSays('Taken back'), findsOneWidget);
  expect(undoButton, findsNothing);
  expect(h.lines, [taken]);
}

void main() {
  for (final hold in [false, true]) {
    testWidgets(
      'point 3: take back from the row by ${hold ? 'holding it' : 'its three-dot button'}',
      (WidgetTester t) async {
        final h = await approvedList(t);
        if (hold) {
          await t.longPress(mockRow('f1'));
          await h.go(t);
        } else {
          await h.press(t, menuOf('f1'));
        }
        expect(takeBackItem, findsOneWidget);
        expect(find.text('Take back approval'), findsOneWidget);
        expect(find.text('Delete'), findsOneWidget);
        expect(h.lines, isEmpty, reason: 'the sheet only asks');
        await h.press(t, takeBackItem);
        expectTakenBack(h);
        expect(
          h.repo.sent.where((m) => '${m['text']}' == taken).single['conv'],
          'c1',
        );
        await h.expectLists(t, open: ['f1', 'f2'], approved: []);
        await h.close(t);
      },
    );
  }

  testWidgets('point 3: Approve works again at once', (WidgetTester t) async {
    final h = await approvedList(t);
    await h.press(t, menuOf('f1'));
    await h.press(t, takeBackItem);
    await h.press(t, toCheck);
    await h.approve(t, 'f1');
    expect(h.lines, [taken, 'Approved: Mock-M-00005 version 3']);
    await h.expectLists(t, open: ['f2'], approved: ['f1']);
    await h.close(t);
  });

  testWidgets('point 3: take back in the opened mock by tapping Approved', (
    WidgetTester t,
  ) async {
    final h = await approvedList(t);
    await h.openMock(t, 'f1');
    await h.press(t, k('admin-preview-approved'));
    expect(takeBackItem, findsOneWidget);
    expect(h.lines, isEmpty);
    await h.press(t, takeBackItem);
    expect(h.lines, [taken]);
    expect(viewer, findsOneWidget);
    expect(
      k('admin-preview-approve'),
      findsOneWidget,
      reason: 'Approve again at once',
    );
    expect(k('admin-preview-approved'), findsNothing);
    expect(find.text('Taken back'), findsOneWidget);
    await h.close(t);
  });

  testWidgets('point 9: a double tap on Take back approval sends once', (
    WidgetTester t,
  ) async {
    final h = await approvedList(t);
    await h.press(t, menuOf('f1'));
    final spot = t.getCenter(takeBackItem);
    await t.tapAt(spot);
    await t.tapAt(spot);
    await h.go(t);
    expect(h.lines, [taken]);
    await h.expectLists(t, open: ['f1', 'f2'], approved: []);
    await h.close(t);
  });

  testWidgets('a screen reader calls the three-dot button More options', (
    WidgetTester t,
  ) async {
    final h = await approvedList(t);
    expect(
      find.descendant(
        of: menuOf('f1'),
        matching: find.bySemanticsLabel('More options'),
        matchRoot: true,
      ),
      findsOneWidget,
    );
    await h.close(t);
  });

  testWidgets('only an approved mock has the button', (WidgetTester t) async {
    final h = TakeBackHost();
    await h.start(t);
    expect(menuOf('f1'), findsNothing);
    await t.longPress(mockRow('f1'));
    await h.go(t);
    expect(takeBackItem, findsNothing);
    await h.close(t);
  });

  testWidgets('point 9: a mock with no chat has no Take back', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    final item = mockItem('f3', 9, version: 1);
    await h.addMocks(t, [
      AdminItem(
        id: item.id,
        kind: item.kind,
        seq: item.seq,
        removed: false,
        fields: {...item.fields}..remove('conv'),
      ),
    ]);
    await h.dashboard(t, approved: listed([(9, 1)]));
    await h.press(t, approvedChip);
    expect(mockRow('f3'), findsOneWidget, reason: 'setup');
    expect(menuOf('f3'), findsNothing);
    await t.longPress(mockRow('f3'));
    await h.go(t);
    expect(takeBackItem, findsNothing);
    await h.close(t);
  });
}

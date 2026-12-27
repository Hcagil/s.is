import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/shown_ids.dart' as ids;
import '../application/admin_file_fakes.dart' show testNowSeconds;

const longName = 'The longest name a mock can have, sixty characters in total.';

/// A narrow phone, 320 wide, with letters [scale] times as big.
Future<void> narrow(WidgetTester t, MockListHost h, double scale) async {
  t.view.physicalSize = const Size(320, 640);
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await h.go(t);
}

/// Inside the 320 wide screen from left to right.
void fits(WidgetTester t, Finder f) {
  final r = t.getRect(f);
  expect(r.left, greaterThanOrEqualTo(0));
  expect(r.right, lessThanOrEqualTo(320));
}

AdminItem message(int seq, String id, int at, {Object? about}) => AdminItem(
  id: 'm:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'at': at,
    'from': 'owner',
    'text': 'text $id',
    'conv': 'c1',
    'about': ?about,
  },
);

void main() {
  // The font of the app: the test font is much wider than any real one.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final inter = FontLoader('Inter');
    for (final w in [400, 500, 600, 700]) {
      inter.addFont(
        File('assets/fonts/Inter-$w.ttf')
            .readAsBytes()
            .then(ByteData.sublistView),
      );
    }
    await inter.load();
  });

  // Test A
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'the two chips can be used on a narrow phone, letters x$scale',
      (t) async {
        final h = MockListHost();
        await h.openPanels(t);
        await h.addMocks(t, [mockItem('f1', 5, name: longName, version: 3)]);
        await h.openTab(t, 'Mock');
        await narrow(t, h, scale);
        expect(t.takeException(), isNull, reason: 'no overflow');
        // 320 wide is a known limit (the row swipes): no overlap, both usable
        expect(t.getRect(toCheck).overlaps(t.getRect(approvedChip)), isFalse);
        for (final chip in [toCheck, approvedChip]) {
          await t.ensureVisible(chip);
          await t.pump();
          expect(chip.hitTestable(), findsOneWidget);
        }
        await h.close(t);
      },
    );
  }

  // Test B
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'the About chip and the message box fit in the half sheet, letters x$scale',
      (t) async {
        final h = MockListHost();
        await h.openPanels(t);
        await h.addMocks(t, [mockItem('f1', 5, name: longName, version: 3)]);
        await h.openTab(t, 'Mock');
        await narrow(t, h, scale);
        t.takeException(); // the tab behind is checked above
        await h.openMockChat(t, 'f1');
        fits(t, aboutChip);
        fits(t, k('admin-talk-input'));
        fits(t, k('admin-talk-send'));
        expect(t.takeException(), isNull, reason: 'no overflow');
        await h.close(t);
      },
    );
  }

  // Test C
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'the last message stays visible above the chip, letters x$scale',
      (t) async {
        final h = MockListHost();
        await h.openPanels(t);
        await h.addMocks(t, [mockItem('f1', 5, name: longName, version: 3)]);
        await h.computer(
          t,
          (seq) => [
            for (var i = 1; i <= 30; i++)
              message(
                seq,
                'm$i',
                testNowSeconds + i,
                about: {'mock': 5, 'name': longName, 'version': 3},
              ),
          ],
        );
        await h.openTab(t, 'Mock');
        await narrow(t, h, scale);
        t.takeException(); // the tab behind is checked above
        await h.openMockChat(t, 'f1');
        final last = find.textContaining('text m30');
        expect(last.hitTestable(), findsOneWidget, reason: 'visible');
        expect(
          t.getBottomLeft(last).dy,
          lessThanOrEqualTo(t.getTopLeft(aboutChip).dy + 1),
          reason: 'not behind the chip',
        );
        for (final e in find.textContaining('About Mock').evaluate()) {
          final box = e.renderObject! as RenderBox;
          final left = box.localToGlobal(Offset.zero).dx;
          expect(left, greaterThanOrEqualTo(0));
          expect(left + box.size.width, lessThanOrEqualTo(320));
        }
        expect(t.takeException(), isNull, reason: 'no overflow');
        await h.close(t);
      },
    );
  }

  // Test D
  testWidgets(
    '200 mocks: the number is 200, the list scrolls to the oldest, approved ones move',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await h.addMocks(t, [
        for (var i = 1; i <= 200; i++)
          mockItem('f$i', i, name: 'Mock $i', version: 1),
      ]);
      await h.go(t, 40);
      await h.openTab(t, 'Mock');
      expect(
        find.descendant(
          of: toCheck,
          matching: find.text(ids.toCheck(200)),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      final list = find
          .descendant(of: k('admin-panel-5'), matching: find.byType(Scrollable))
          .last;
      await t.scrollUntilVisible(
        mockRow('f1'),
        600,
        scrollable: list,
        maxScrolls: 100,
      );
      expect(mockRow('f1'), findsOneWidget);
      await h.approvedOnComputer(t, [
        for (var i = 1; i <= 200; i++)
          if (i != 100) {'n': i, 'v': 1},
      ]);
      expect(
        find.descendant(
          of: toCheck,
          matching: find.text(ids.toCheck(1)),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      expect(mockRow('f100'), findsOneWidget);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );
}

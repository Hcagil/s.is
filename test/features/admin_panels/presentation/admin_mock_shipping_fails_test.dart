import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

const taken = 'Approval taken back: Mock-M-00005 version 3';
const notSent = 'Not sent. The approval still counts.';

void main() {
  group('shipping started', () {
    for (final (v, started) in [(3, true), (4, true), (2, false)]) {
      testWidgets(
        'point 4: version 3 here, shipping version $v: ${started ? 'no way to take it back' : 'it can be taken back'}',
        (t) async {
          final h = TakeBackHost();
          await h.start(t);
          await h.dashboard(
            t,
            approved: listed([(5, 3), (7, 1)]),
            shipping: {'5': v},
          );
          await h.press(t, approvedChip);
          expect(menuOf('f1'), started ? findsNothing : findsOneWidget);
          expect(shippingOn('f1'), started ? findsOneWidget : findsNothing);
          expect(
            find.text('Shipping has started'),
            started ? findsOneWidget : findsNothing,
          );
          expect(
            menuOf('f2'),
            findsOneWidget,
            reason: 'the other mock is not touched',
          );
          await t.longPress(mockRow('f1'));
          await h.go(t);
          expect(takeBackItem, started ? findsNothing : findsOneWidget);
          await h.close(t);
        },
      );
    }

    testWidgets(
      'point 4: shipping started: a tap on Approved in the opened mock offers nothing',
      (t) async {
        final h = TakeBackHost();
        await h.start(t);
        await h.dashboard(t, approved: listed([(5, 3)]), shipping: {'5': 3});
        await h.press(t, approvedChip);
        await h.openMock(t, 'f1');
        await t.tap(k('admin-preview-approved'), warnIfMissed: false);
        await h.go(t);
        expect(takeBackItem, findsNothing);
        expect(h.lines, isEmpty);
        await h.close(t);
      },
    );

    testWidgets(
      'point 8: the computer refuses a take-back because shipping started: Approved again, the row says why',
      (t) async {
        final h = TakeBackHost();
        await h.start(t);
        await h.dashboard(t, approved: listed([(5, 3)]));
        await h.takeBack(t, 'f1');
        await h.expectLists(
          t,
          open: ['f1', 'f2'],
          approved: [],
          reason: 'setup',
        );
        await h.dashboard(t, approved: listed([(5, 3)]), shipping: {'5': 3});
        await h.expectLists(t, open: ['f2'], approved: ['f1']);
        await h.press(t, approvedChip);
        expect(shippingOn('f1'), findsOneWidget);
        expect(menuOf('f1'), findsNothing);
        await h.close(t);
      },
    );

    for (final MapEntry(key: name, value: bad) in <String, Object?>{
      'a text': 'x',
      'a number': 7,
      'a list': [5, 3],
      'a word as number': {'five': 3},
      'a text as version': {'5': 'v3'},
      'no version': {'5': null},
    }.entries) {
      testWidgets('bad mock_shipping, $name: like no field', (t) async {
        final h = TakeBackHost();
        await h.start(t);
        await h.dashboard(t, approved: listed([(5, 3)]), shipping: bad);
        expect(t.takeException(), isNull);
        await h.press(t, approvedChip);
        expect(menuOf('f1'), findsOneWidget);
        expect(shippingOn('f1'), findsNothing);
        await h.close(t);
      });
    }

    testWidgets('a bad entry beside a good one: the good one counts', (
      t,
    ) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.dashboard(
        t,
        approved: listed([(5, 3)]),
        shipping: {'x': 1, '7': null, '5': 3},
      );
      await h.press(t, approvedChip);
      expect(shippingOn('f1'), findsOneWidget);
      await h.close(t);
    });
  });

  group('sending fails', () {
    Future<TakeBackHost> failed(WidgetTester t, String way) async {
      final h = TakeBackHost();
      await h.start(t);
      if (way == 'Undo') {
        await h.approve(t, 'f1');
        h.repo.sendResult = const Err(NetworkFailure('x'));
        await h.press(t, undoButton);
      } else {
        await h.dashboard(t, approved: listed([(5, 3)]));
        h.repo.sendResult = const Err(NetworkFailure('x'));
        await h.takeBack(t, 'f1');
      }
      return h;
    }

    for (final way in ['Undo', 'Take back approval']) {
      testWidgets(
        '$way fails: the bar says so with Try again, nothing changes',
        (t) async {
          final h = await failed(t, way);
          expect(barSays(notSent), findsOneWidget);
          expect(
            find.descendant(of: undoBar, matching: find.text('Try again')),
            findsOneWidget,
          );
          expect(undoButton, findsNothing);
          await h.expectLists(t, open: ['f2'], approved: ['f1']);
          await h.close(t);
        },
      );

      testWidgets('$way fails, Try again works: taken back, sent once more', (
        t,
      ) async {
        final h = await failed(t, way);
        final before = h.lines.length;
        h.repo.sendResult = null;
        await h.press(t, retryButton);
        expect(h.lines.length, before + 1);
        expect(h.lines.last, taken);
        expect(barSays(notSent), findsNothing);
        await h.expectLists(t, open: ['f1', 'f2'], approved: []);
        await h.close(t);
      });

      testWidgets('$way fails twice: still Approved', (t) async {
        final h = await failed(t, way);
        await h.press(t, retryButton);
        expect(barSays(notSent), findsOneWidget);
        expect(retryButton, findsOneWidget);
        await h.expectLists(t, open: ['f2'], approved: ['f1']);
        await h.close(t);
      });

      testWidgets('$way failed: nothing is sent again by itself', (t) async {
        final h = await failed(t, way);
        final before = h.lines.length;
        h.repo.sendResult = null;
        await h.go(t, 100);
        await h.dashboard(t, approved: listed([(5, 3)]));
        await h.go(t, 100);
        expect(h.lines.length, before);
        await h.expectLists(t, open: ['f2'], approved: ['f1']);
        await h.close(t);
      });
    }

    testWidgets('a double tap on Try again sends once more only', (t) async {
      final h = await failed(t, 'Undo');
      final before = h.lines.length;
      h.repo.sendResult = null;
      final spot = t.getCenter(retryButton);
      await t.tapAt(spot);
      await t.tapAt(spot);
      await h.go(t);
      expect(h.lines.length, before + 1);
      await h.close(t);
    });

    // Point 25 of the approved list (Mock-M-00015); before: it stayed open.
    testWidgets('look 25: Approve fails: the mock closes, no bar', (t) async {
      final h = TakeBackHost();
      await h.start(t);
      h.repo.sendResult = const Err(NetworkFailure('x'));
      await h.openMock(t, 'f1');
      await h.tap(t, 'admin-preview-approve');
      await h.go(t, 40);
      expect(k('admin-preview-approve'), findsNothing);
      expect(mockRow('f1'), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(undoBar, findsNothing);
      await h.close(t);
    });
  });
}

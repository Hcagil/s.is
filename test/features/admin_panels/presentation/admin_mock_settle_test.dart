import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

const both = ['f1', 'f2'];

/// Approved and undone on the phone before the computer ever listed it.
Future<TakeBackHost> neverListed(WidgetTester t, {int? version = 3}) async {
  final h = TakeBackHost();
  await h.start(t, version: version);
  await h.approve(t, 'f1');
  await h.press(t, undoButton);
  return h;
}

/// Listed by the computer, then taken back on the phone.
Future<TakeBackHost> wasListed(WidgetTester t) async {
  final h = TakeBackHost();
  await h.start(t);
  await h.dashboard(t, approved: listed([(5, 3)]));
  await h.takeBack(t, 'f1');
  return h;
}

void main() {
  testWidgets('point 6: taken back while the computer still lists it', (
    WidgetTester t,
  ) async {
    final h = await wasListed(t);
    await h.expectLists(t, open: both, approved: [], reason: 'still listed');
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.expectLists(
      t,
      open: both,
      approved: [],
      reason: 'listed once more',
    );
    await h.dashboard(t, approved: []);
    await h.expectLists(t, open: both, approved: [], reason: 'dropped');
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.expectLists(
      t,
      open: ['f2'],
      approved: ['f1'],
      reason: 'a new written approval',
    );
    await h.close(t);
  });

  testWidgets('point 6: never listed: a late listing does not bring it back', (
    WidgetTester t,
  ) async {
    final h = await neverListed(t);
    await h.dashboard(t, approved: []);
    await h.expectLists(t, open: both, approved: [], reason: 'stays open');
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.expectLists(t, open: both, approved: [], reason: 'a late listing');
    await h.close(t);
  });

  testWidgets(
    'gap B: never listed, the computer names it taken back: a later listing counts',
    (WidgetTester t) async {
      final h = await neverListed(t);
      await h.dashboard(t, approved: [], takenBack: {'5': 3});
      await h.expectLists(
        t,
        open: both,
        approved: [],
        reason: 'taken back on the computer too',
      );
      await h.dashboard(t, approved: listed([(5, 3)]));
      await h.expectLists(
        t,
        open: ['f2'],
        approved: ['f1'],
        reason: 'a new written approval',
      );
      await h.close(t);
    },
  );

  for (final v in [2, 4]) {
    testWidgets(
      'gap B: the computer names version $v, not 3: a listing does not count',
      (WidgetTester t) async {
        final h = await neverListed(t);
        await h.dashboard(t, approved: [], takenBack: {'5': v});
        await h.dashboard(t, approved: listed([(5, 3)]));
        await h.expectLists(t, open: both, approved: [], reason: 'stays open');
        await h.close(t);
      },
    );
  }

  testWidgets('gap B: named as taken back and as approved at once: To check', (
    WidgetTester t,
  ) async {
    final h = await neverListed(t);
    await h.dashboard(t, approved: listed([(5, 3)]), takenBack: {'5': 3});
    await h.expectLists(t, open: both, approved: [], reason: 'stays open');
    await h.close(t);
  });

  testWidgets('gap B: a mock without a version is never matched', (
    WidgetTester t,
  ) async {
    final h = await neverListed(t, version: null);
    await h.dashboard(t, approved: [], takenBack: {'5': 1});
    await h.dashboard(t, approved: listed([(5, 1)]));
    await h.expectLists(t, open: both, approved: [], reason: 'stays open');
    await h.close(t);
  });

  const badMocks = {
    'a text': 'x',
    'a number': 7,
    'a list': [5, 3],
    'a word as number': {'five': 3},
    'a text as version': {'5': 'v3'},
    'no version': {'5': null},
  };

  for (final entry in badMocks.entries) {
    testWidgets('bad mock_taken_back, ${entry.key}: like no field', (
      WidgetTester t,
    ) async {
      final h = await neverListed(t);
      await h.dashboard(t, approved: [], takenBack: entry.value);
      expect(t.takeException(), isNull);
      await h.dashboard(t, approved: listed([(5, 3)]));
      await h.expectLists(t, open: both, approved: [], reason: 'stays open');
      await h.close(t);
    });
  }

  testWidgets('a bad entry beside a good one: the good one counts', (
    WidgetTester t,
  ) async {
    final h = await neverListed(t);
    await h.dashboard(t, approved: [], takenBack: {'x': 1, '7': null, '5': 3});
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.expectLists(
      t,
      open: ['f2'],
      approved: ['f1'],
      reason: 'the good one counts',
    );
    await h.close(t);
  });

  testWidgets('point 6: the last action counts: approve, undo, approve', (
    WidgetTester t,
  ) async {
    final h = await neverListed(t);
    await h.approve(t, 'f1');
    await h.expectLists(
      t,
      open: ['f2'],
      approved: ['f1'],
      reason: 'approved last',
    );
    await h.dashboard(t, approved: listed([(5, 3)]));
    await h.expectLists(
      t,
      open: ['f2'],
      approved: ['f1'],
      reason: 'the computer agrees',
    );
    expect(h.lines, hasLength(3));
    await h.close(t);
  });

  testWidgets('point 6: a new version starts To check', (WidgetTester t) async {
    final h = await wasListed(t);
    await h.press(t, toCheck);
    await h.addMocks(t, [mockItem('f3', 5, version: 4)]);
    expect(mockRow('f3'), findsOneWidget);
    await h.press(t, approvedChip);
    expect(mockRow('f3'), findsNothing);
    await h.close(t);
  });

  for (final wasThere in [true, false]) {
    testWidgets(
      'point 9: a restart keeps the take-back (${wasThere ? 'listed' : 'never listed'})',
      (WidgetTester t) async {
        final h = wasThere ? await wasListed(t) : await neverListed(t);
        await h.close(t);
        final again = TakeBackHost(store: h.store, root: h.root);
        again.startWith(listed([(5, 3)]));
        await again.openPanels(t);
        await again.openTab(t, 'Mock');
        await again.expectLists(
          t,
          open: both,
          approved: [],
          reason: 'after the restart',
        );
        await again.close(t);
      },
    );
  }
}

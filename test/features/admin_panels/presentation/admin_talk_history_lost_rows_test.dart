import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

// A phone that lost its rows keeps a marker with hist_at: opening the
// conversation must ask the computer for the history again.

/// Builds the widget under test inside a MaterialApp with the required
/// providers and theme.  The optional [size] can be used to override the
/// logical size of the view for tests that need a specific screen size.
Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey('base-open'),
                onPressed: () => showAdminPanels(ctx),
                child: const Text('Base'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // open the Admin Panels route
  await tester.tap(find.byKey(const ValueKey('base-open')));
  await tester.pumpAndSettle();
}

const _recent = testNowSeconds - 60;

void main() {
  late ProviderContainer container;
  late FakeAdminRepository repo;

  setUp(() {
    repo = FakeAdminRepository();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
        ),
      ],
    );
  });

  // Unmounts the screen so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });
  }

  /// Helper to create a conversation item.
  AdminItem convItem(
    String id, {
    int? histAt,
    int? histN,
    bool? full,
    int? n,
  }) => AdminItem(
    id: 'c:$id',
    kind: 'talk',
    seq: 1,
    removed: false,
    fields: {
      'id': id,
      'topic': 'Topic $id',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
      'hist_at': ?histAt,
      'hist_n': ?histN,
      'full': ?full,
      'n': ?n,
    },
  );

  /// Helper to create a talk message item.
  AdminItem talkMsg(String conv, String id, {int seq = 2}) => AdminItem(
    id: 'm:$id',
    kind: 'talk',
    seq: seq,
    removed: false,
    fields: {
      'id': id,
      'at': 1000,
      'from': 'manager',
      'text': 'hello $id',
      'conv': conv,
    },
  );

  /// Finder for the conversation tile.
  Finder tileOf(String id) => find.byKey(ValueKey('admin-conv-tile-$id'));

  /// Helper to open the Talk list.
  Future<void> openTalk(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Helper to open a conversation.
  Future<void> openConv(WidgetTester tester, String id) async {
    await tester.tap(tileOf(id));
    await tester.pumpAndSettle();
  }

  /// Finder for the loading indicator.
  Finder loading = find.byKey(const ValueKey('admin-talk-history-loading'));

  /// Finder for the older-missing hint.
  Finder older = find.byKey(const ValueKey('admin-talk-older-missing'));

  /// Finder for the truncated hint.
  Finder trunc = find.byKey(const ValueKey('admin-talk-truncated'));

  /// Push a history response into the fake repo.
  Future<void> push(WidgetTester t, List<AdminItem> items, {int n = 2}) async {
    repo.fetchQueue.add([
      snapRow(n, n, snapId: 's$n', cursor: 5 + n, items: items),
    ]);
    await container.read(adminPanelsProvider.notifier).refresh();
    await t.pumpAndSettle();
  }

  int asked() => repo.sent
      .where((m) => m['kind'] == 'history' && m['conv'] == 'c1')
      .length;

  Future<void> openWith(WidgetTester tester, List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
  }

  Future<void> reopen(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openConv(tester, 'c1');
  }

  // Group: asks again
  scene('marker says 3 messages, phone holds none: opening asks once', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
    ]);
    expect(asked(), 1);
  });

  scene('marker says 3 messages, phone holds 2: opening asks once', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
    ]);
    expect(asked(), 1);
  });

  // Group: does not ask
  scene('phone holds exactly the 3 messages: no request', (tester) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
      talkMsg('c1', 'm3'),
    ]);
    expect(asked(), 0);
  });

  scene('phone holds more than the marker says: no request', (tester) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
      talkMsg('c1', 'm3'),
      talkMsg('c1', 'm4'),
    ]);
    expect(asked(), 0);
  });

  scene('history cut by the computer and fully held: no request', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: false, n: 10),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
      talkMsg('c1', 'm3'),
    ]);
    expect(asked(), 0);
  });

  scene('an owner line with a file id and no file row counts as held', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
      AdminItem(
        id: 'm:m3',
        kind: 'talk',
        seq: 4,
        removed: false,
        fields: {
          'id': 'm3',
          'at': 1000,
          'from': 'owner',
          'text': 'file line',
          'conv': 'c1',
          'file_id': 'abc',
        },
      ),
    ]);
    expect(asked(), 0);
  });

  // Group: as today
  scene('no hist_at: asks, also when messages are held', (tester) async {
    await openWith(tester, [
      convItem('c1', n: 2),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
    ]);
    expect(asked(), 1);
  });

  scene('hist_at without hist_n (older computer side): no request', (
    tester,
  ) async {
    await openWith(tester, [convItem('c1', histAt: _recent, n: 3)]);
    expect(asked(), 0);
  });

  // Group: no loop
  scene(
    'an answer that is still too short does not ask again in the same opening',
    (tester) async {
      await openWith(tester, [
        convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
      ]);
      expect(asked(), 1);
      await push(tester, [
        convItem('c1', histAt: _recent + 30, histN: 3, full: true, n: 3),
        talkMsg('c1', 'm1'),
      ], n: 2);
      await push(tester, [
        convItem('c1', histAt: _recent + 30, histN: 3, full: true, n: 3),
        talkMsg('c1', 'm1'),
      ], n: 3);
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(asked(), 1);
    },
  );

  scene('no answer at all does not ask again in the same opening', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
    ]);
    expect(asked(), 1);
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(asked(), 1);
  });

  scene('always answered short: one request per opening, then the hint', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
    ]);
    for (var opening = 1; opening <= 3; opening++) {
      if (opening > 1) await reopen(tester);
      expect(asked(), opening);
      expect(loading, findsOneWidget);
      await push(tester, [
        convItem(
          'c1',
          histAt: _recent + opening,
          histN: 3,
          full: true,
          n: 3,
        ),
        talkMsg('c1', 'm1'),
      ], n: opening + 1);
      expect(asked(), opening);
      expect(loading, findsNothing);
      expect(trunc, findsOneWidget);
      expect(find.text('hello m1'), findsOneWidget);
    }
  });

  scene('never answered: after 30 seconds the hint replaces loading', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
    ]);
    await tester.pump(const Duration(seconds: 28));
    expect(loading, findsOneWidget);
    expect(trunc, findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(loading, findsNothing);
    expect(trunc, findsOneWidget);
    expect(asked(), 1);
    await reopen(tester);
    expect(asked(), 2);
    expect(loading, findsOneWidget);
  });

  // Group: what the screen says
  scene('while messages are missing the screen says so', (tester) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
    ]);
    expect(
      loading.evaluate().length +
          older.evaluate().length +
          trunc.evaluate().length,
      greaterThan(0),
    );
  });

  scene('the loading line shows until the asked history arrives', (
    tester,
  ) async {
    await openWith(tester, [
      convItem('c1', histAt: _recent, histN: 3, full: true, n: 3),
    ]);
    expect(loading, findsOneWidget);
    await push(tester, [
      convItem('c1', histAt: _recent + 30, histN: 3, full: true, n: 3),
      talkMsg('c1', 'm1'),
      talkMsg('c1', 'm2'),
      talkMsg('c1', 'm3'),
    ]);
    expect(loading, findsNothing);
    expect(trunc, findsNothing);
    expect(find.text('hello m1'), findsOneWidget);
    expect(find.text('hello m3'), findsOneWidget);
  });
}

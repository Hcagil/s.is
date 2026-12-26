import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../application/admin_fakes.dart';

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
        home: const AdminPanelsScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  late ProviderContainer container;
  late HeldRepo repo;
  late FakeAdminSnapshotStore store;
  DateTime now = DateTime.utc(2026, 1, 1, 12);

  setUp(() {
    now = DateTime.utc(2026, 1, 1, 12);
    repo = HeldRepo();
    store = FakeAdminSnapshotStore();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(store),
        adminClockProvider.overrideWithValue(() => now),
      ],
    );
  });

  /// Unmounts the screen so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });
  }

  /// Helper to expect the connection icon state.
  void expectConn(String s) {
    for (final k in ['direct', 'cloud', 'connecting', 'offline']) {
      expect(
        find.byKey(ValueKey('admin-conn-$k')),
        k == s ? findsOneWidget : findsNothing,
        reason: 'icon state $k',
      );
    }
  }

  /// Moves the app's clock and the timers together.
  Future<void> advance(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await t.pump();
    }
  }

  /// Helper to compute the epoch seconds for a given age in seconds.
  int at(int age) => now.millisecondsSinceEpoch ~/ 1000 - age;

  /// Helper to create a dashboard item with the given fields.
  AdminItem dash(Map<String, Object?> extra, {int id = 1, int cursor = 5}) {
    final fields = {'working': [], 'sessions': [], ...extra};
    return AdminItem(
      id: 'dashboard',
      kind: 'dashboard',
      seq: id,
      removed: false,
      fields: fields,
    );
  }

  /// Helper to create a snapshot row containing the dashboard item.
  AdminRow dashRow(Map<String, Object?> extra, {int id = 1, int cursor = 5}) {
    return snapRow(
      id,
      id,
      cursor: cursor,
      items: [dash(extra, id: id, cursor: cursor)],
    );
  }

  /// Snapshot row helper for non‑dashboard rows.
  AdminRow snapRow1() => snapRow(1, 1, cursor: 5, items: [qItem('q1')]);

  // 1
  scene(
    'red counts 20 s from the start of the first failed round, not from its end',
    (tester) async {
      repo.fetchQueue = [
        [snapRow1()],
      ];
      await _pump(tester, container);
      expectConn('cloud');

      final held = Completer<Result<List<AdminRow>>>();
      repo.fetchHold = held;
      await advance(tester, 5); // poll starts
      expectConn('cloud');
      await advance(tester, 8);
      held.complete(Err(NetworkFailure('x')));
      repo.fetchHold = null;
      repo.fetchFail = Err(NetworkFailure('x'));
      await advance(tester, 11);
      expectConn('connecting');
      await advance(tester, 2);
      expectConn('offline');
    },
  );

  // 2
  scene('a tap turns orange at once and starts exactly one new round', (
    tester,
  ) async {
    repo.fetchFail = Err(NetworkFailure('x'));
    await _pump(tester, container);
    await advance(tester, 21);
    expectConn('offline');
    repo.fetchFail = null;
    final held = Completer<Result<List<AdminRow>>>();
    repo.fetchHold = held;
    final n = repo.fetchCalls.length;
    await tester.tap(find.byKey(const ValueKey('admin-conn-offline')));
    await tester.pump();
    expect(repo.fetchCalls.length, n + 1);
    await advance(tester, 3);
    expect(repo.fetchCalls.length, n + 1);
    held.complete(Ok([snapRow1()]));
    repo.fetchHold = null;
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
  });

  // 3
  scene('a tap replaces a hanging round and its late error changes nothing', (
    tester,
  ) async {
    await _pump(tester, container);
    expectConn('cloud');
    final old = Completer<Result<List<AdminRow>>>();
    repo.fetchHold = old;
    await advance(tester, 5);
    repo.fetchHold = null;
    final n = repo.fetchCalls.length;
    await tester.tap(find.byKey(const ValueKey('admin-conn-cloud')));
    await tester.pump();
    await tester.pump();
    expect(repo.fetchCalls.length, n + 1);
    expectConn('cloud');
    old.complete(Err(NetworkFailure('x')));
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
    final m = repo.fetchCalls.length;
    await advance(tester, 25);
    expectConn('cloud');
    expect(repo.fetchCalls.length, greaterThan(m));
  });

  // 4
  scene(
    'back after more than 12 s: orange and a read at once, background time does not count',
    (tester) async {
      repo.fetchQueue = [
        [
          dashRow({'at': at(0)}),
        ],
      ];
      await _pump(tester, container);
      expectConn('cloud');

      // leave foreground
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      now = now.add(const Duration(seconds: 100));
      await tester.pump(const Duration(seconds: 100));
      repo.fetchFail = Err(NetworkFailure('x'));
      final n = repo.fetchCalls.length;

      // come back
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expectConn('connecting');
      expect(repo.fetchCalls.length, n + 1);
      await advance(tester, 4);
      expectConn('connecting');
      await advance(tester, 17);
      expectConn('offline');
    },
  );

  // 5
  scene(
    'after a lock the icon is right again even when the old round still hangs',
    (tester) async {
      repo.fetchQueue = [
        [
          dashRow({'at': at(0)}),
        ],
      ];
      await _pump(tester, container);
      expectConn('cloud');

      final old = Completer<Result<List<AdminRow>>>();
      repo.fetchHold = old;
      await advance(tester, 5);
      final c = container.read(adminPanelsProvider.notifier);
      c.lock();
      await tester.pump();
      repo.fetchHold = null;
      unawaited(c.open('r'));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expectConn('cloud');
      old.complete(Err(NetworkFailure('x')));
      await tester.pump();
      await tester.pump();
      expectConn('cloud');
    },
  );

  // 6
  scene(
    'cold start with an old saved Dashboard: orange, red after 20 s if the new copy never comes',
    (tester) async {
      repo.fetchQueue = [
        [
          dashRow({'at': at(0)}),
        ],
      ];
      await _pump(tester, container);
      expectConn('cloud');

      await tester.pumpWidget(const SizedBox());
      container.dispose();

      now = now.add(const Duration(seconds: 600));
      repo = HeldRepo()
        ..fetchQueue = [
          [deltaRow(10, 5, cursor: 10, items: [])],
        ]
        ..downSeq[1] = 1;
      container = ProviderContainer(
        overrides: [
          adminPanelsRepositoryProvider.overrideWithValue(repo),
          adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
          adminSnapshotStoreProvider.overrideWithValue(store),
          adminClockProvider.overrideWithValue(() => now),
        ],
      );
      await _pump(tester, container);
      expectConn('connecting');
      await advance(tester, 19);
      expectConn('connecting');
      await advance(tester, 2);
      expectConn('offline');
      expect(repo.sent.map((m) => m['kind']), contains('resync'));
    },
  );

  // 7
  scene(
    'cold start with an old saved Dashboard and no gap: the first round decides',
    (tester) async {
      repo.fetchQueue = [
        [
          dashRow({'at': at(0)}),
        ],
      ];
      await _pump(tester, container);
      expectConn('cloud');

      await tester.pumpWidget(const SizedBox());
      container.dispose();

      now = now.add(const Duration(seconds: 600));
      repo = HeldRepo()..fetchQueue = [];
      container = ProviderContainer(
        overrides: [
          adminPanelsRepositoryProvider.overrideWithValue(repo),
          adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
          adminSnapshotStoreProvider.overrideWithValue(store),
          adminClockProvider.overrideWithValue(() => now),
        ],
      );
      await _pump(tester, container);
      expectConn('offline');
    },
  );
}

/// Fake repository that allows controlled failures and holds.
class HeldRepo extends FakeAdminRepository {
  Completer<Result<List<AdminRow>>>? fetchHold;
  Result<List<AdminRow>>? fetchFail;
  Result<AdminStatus?>? statusFail;

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) {
    if (fetchFail != null) {
      fetchCalls.add(afterId);
      return Future.value(fetchFail!);
    }
    final h = fetchHold;
    if (h != null) {
      fetchCalls.add(afterId);
      return h.future;
    }
    return super.fetch(afterId);
  }

  @override
  Future<Result<AdminStatus?>> status() {
    final f = statusFail;
    if (f != null) {
      statusCalls++;
      return Future.value(f);
    }
    return super.status();
  }
}

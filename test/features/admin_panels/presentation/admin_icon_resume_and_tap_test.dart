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

  /// Helper to leave the app (hidden → paused).
  Future<void> leave(WidgetTester t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
  }

  /// Helper to come back to the app (hidden → inactive → resumed).
  Future<void> comeBack(WidgetTester t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
  }

  // 1
  scene('back after 14 s: orange at once and one more read while it runs', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expectConn('cloud');

    final held = Completer<Result<List<AdminRow>>>();
    repo.fetchHold = held;
    // the controller is switched off the screen directly, without the app lifecycle:
    final c = container.read(adminPanelsProvider.notifier);
    c.setForeground(false);
    await advance(tester, 14);
    final n = repo.fetchCalls.length;
    c.setForeground(true);
    await tester.pump();
    await tester.pump();
    expectConn('connecting');
    expect(repo.fetchCalls.length, n + 1);
  });

  // 2
  scene('back after 8 s: no orange', (tester) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expectConn('cloud');

    final held = Completer<Result<List<AdminRow>>>();
    repo.fetchHold = held;
    final c = container.read(adminPanelsProvider.notifier);
    c.setForeground(false);
    await advance(tester, 8);
    c.setForeground(true);
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
  });

  // 3
  scene(
    'back and the read fails: orange at 19 s, red at 21 s counted from the return',
    (tester) async {
      repo.fetchQueue = [
        [
          dashRow({'at': at(0)}),
        ],
      ];
      await _pump(tester, container);
      expectConn('cloud');

      await leave(tester);
      await advance(tester, 100);
      repo.fetchFail = Err(NetworkFailure('x'));
      await comeBack(tester);
      expectConn('connecting');
      await advance(tester, 19);
      expectConn('connecting');
      await advance(tester, 2);
      expectConn('offline');
    },
  );

  // 4
  scene(
    'a failure that was running when he left: background time does not count',
    (tester) async {
      repo.fetchFail = Err(NetworkFailure('x'));
      await _pump(tester, container);
      await advance(tester, 10);
      expectConn('connecting');
      final c = container.read(adminPanelsProvider.notifier);
      c.setForeground(false);
      await advance(tester, 100);
      c.setForeground(true);
      await tester.pump();
      await tester.pump();
      expectConn('connecting');
      await advance(tester, 27);
      expectConn('offline');
    },
  );

  scene('after a lock with a read that never completes the panels read again', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expectConn('cloud');
    final held = Completer<Result<List<AdminRow>>>();
    repo.fetchHold = held;
    await advance(tester, 5);
    final c = container.read(adminPanelsProvider.notifier);
    c.lock();
    await tester.pump();
    repo.fetchHold = null;
    final n = repo.fetchCalls.length;
    unawaited(c.open('r'));
    c.setForeground(true);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(repo.fetchCalls.length, greaterThan(n));
    expectConn('cloud');
    final m = repo.fetchCalls.length;
    await advance(tester, 6);
    expect(repo.fetchCalls.length, greaterThan(m));
    expectConn('cloud');
    held.complete(Err(NetworkFailure('x')));
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
  });

  scene(
    'a tap over a hung read: reads go on in their rhythm and the old answer adds none',
    (tester) async {
      repo.fetchQueue = [
        [
          dashRow({'at': at(0)}),
        ],
      ];
      await _pump(tester, container);
      expectConn('cloud');
      final held = Completer<Result<List<AdminRow>>>();
      repo.fetchHold = held;
      await advance(tester, 5);
      repo.fetchHold = null;
      await tester.tap(find.byKey(const ValueKey('admin-conn-cloud')));
      await tester.pump();
      await tester.pump();
      var n = repo.fetchCalls.length;
      await advance(tester, 30);
      expect(repo.fetchCalls.length, inInclusiveRange(n + 5, n + 7));
      expectConn('cloud');
      n = repo.fetchCalls.length;
      held.complete(Err(NetworkFailure('x')));
      await tester.pump();
      await tester.pump();
      expect(repo.fetchCalls.length, n);
      expectConn('cloud');
      final times = <int>[];
      var last = repo.fetchCalls.length;
      for (var s = 1; s <= 15; s++) {
        await advance(tester, 1);
        if (repo.fetchCalls.length != last) {
          times.add(s);
          last = repo.fetchCalls.length;
        }
      }
      expect(times.length, inInclusiveRange(2, 3));
      for (var i = 1; i < times.length; i++) {
        expect(times[i] - times[i - 1], 5);
      }
    },
  );

  // 7b
  scene('a tapped-over read that ends late does not move the next read', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expectConn('cloud');
    final held = Completer<Result<List<AdminRow>>>();
    repo.fetchHold = held;
    await advance(tester, 5);
    repo.fetchHold = null;
    await tester.tap(find.byKey(const ValueKey('admin-conn-cloud')));
    await tester.pump();
    await tester.pump();
    var n = repo.fetchCalls.length;
    // wait for the next poll read, so the rhythm is known
    for (var i = 0; i < 10 && repo.fetchCalls.length == n; i++) {
      await advance(tester, 1);
    }
    expect(repo.fetchCalls.length, n + 1, reason: 'setup: a poll read');
    n = repo.fetchCalls.length;
    await advance(tester, 3);
    held.complete(Err(NetworkFailure('x')));
    await tester.pump();
    await tester.pump();
    await advance(tester, 1);
    expect(repo.fetchCalls.length, n, reason: '4 s after the read');
    await advance(tester, 1);
    expect(repo.fetchCalls.length, n + 1, reason: '5 s after the read');
  });

  // 7
  scene('ten taps with every read hanging leave at most 3 open', (
    tester,
  ) async {
    repo.fetchHold = Completer<Result<List<AdminRow>>>();
    await _pump(tester, container);
    await advance(tester, 5);
    final n = repo.fetchCalls.length;
    for (var i = 0; i < 10; i++) {
      final f =
          find.byKey(const ValueKey('admin-conn-cloud')).evaluate().isNotEmpty
          ? 'cloud'
          : find
                .byKey(const ValueKey('admin-conn-offline'))
                .evaluate()
                .isNotEmpty
          ? 'offline'
          : 'connecting';
      await tester.tap(find.byKey(ValueKey('admin-conn-$f')));
      await tester.pump();
      await advance(tester, 1);
    }
    expect(repo.fetchCalls.length - n, lessThanOrEqualTo(2));
    await advance(tester, 30);
    expect(repo.fetchCalls.length - n, lessThanOrEqualTo(2));
  });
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

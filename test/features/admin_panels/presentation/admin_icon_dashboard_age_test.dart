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
  DateTime now = DateTime.utc(2026, 1, 1, 12);

  setUp(() {
    now = DateTime.utc(2026, 1, 1, 12);
    repo = HeldRepo();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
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

  bool hasSnap() => container.read(adminPanelsProvider).hasSnapshot;
  bool failed() => container.read(adminPanelsProvider).failure != null;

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

  /// Dashboard item for test 6.
  final AdminItem dashboardItem = AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {'working': [], 'sessions': [], 'stale': true},
  );

  // 1
  scene('Dashboard 299 s old is blue', (tester) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(299)}),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
  });

  // 2
  scene('Dashboard 300 s old is blue', (tester) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(300)}),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
  });

  // 3
  scene('Dashboard 301 s old is red at once', (tester) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(301)}),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('offline');
  });

  // 4
  scene('a Dashboard without a time is blue', (tester) async {
    repo.fetchQueue = [
      [dashRow({})],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
  });

  // 5
  scene('no Dashboard at all is blue', (tester) async {
    repo.fetchQueue = [
      [snapRow1()],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
  });

  // 6
  scene('a stale mark is red even with a fresh time', (tester) async {
    repo.fetchQueue = [
      [
        dashRow({'stale': true, 'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('offline');
  });

  // 7
  scene('red stays until newer Dashboard data, no flapping', (tester) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(301)}),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('offline');

    for (var i = 0; i <= 5; i++) {
      await advance(tester, 5);
      expectConn('offline');
    }

    // Add newer data
    repo.fetchQueue.add([
      dashRow({'at': at(0)}, id: 2, cursor: 6),
    ]);
    await advance(tester, 6);
    expectConn('cloud');
  });

  // 8
  scene('blue turns red when the Dashboard gets older than 300 s', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(290)}),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');

    await advance(tester, 9);
    expectConn('cloud');

    await advance(tester, 7);
    expectConn('offline');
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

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

  // Scene 1: late status failure of a tapped-over round changes nothing
  scene('a late status failure of a tapped-over round changes nothing', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expectConn('cloud');

    final held = Completer<Result<AdminStatus?>>();
    repo.statusHold = held;
    final s0 = repo.statusCalls;
    final f0 = repo.fetchCalls.length;

    // advance one second at a time until the next poll asks for the status (at most 10 s)
    for (var i = 0; i < 10 && repo.statusCalls == s0; i++) {
      await advance(tester, 1);
    }
    expect(repo.statusCalls, s0 + 1, reason: 'setup: a round waits for status');
    expect(repo.fetchCalls.length, f0, reason: 'setup: it has not read yet');

    repo.statusHold = null;
    await tester.tap(find.byKey(const ValueKey('admin-conn-cloud')));
    await tester.pump();
    await tester.pump();

    final n = repo.fetchCalls.length;
    expect(n, greaterThan(f0), reason: 'setup: the new round read');
    expectConn('cloud');

    held.complete(Err(NetworkFailure('x')));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(repo.fetchCalls.length, n, reason: 'the old round adds no read');
    expectConn('cloud');
  });

  // Scene 2: late status answer of a tapped-over round adds no read
  scene('a late status answer of a tapped-over round adds no read', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        dashRow({'at': at(0)}),
      ],
    ];
    await _pump(tester, container);
    expectConn('cloud');

    final held = Completer<Result<AdminStatus?>>();
    repo.statusHold = held;
    final s0 = repo.statusCalls;
    final f0 = repo.fetchCalls.length;

    for (var i = 0; i < 10 && repo.statusCalls == s0; i++) {
      await advance(tester, 1);
    }
    expect(repo.statusCalls, s0 + 1, reason: 'setup: a round waits for status');
    expect(repo.fetchCalls.length, f0, reason: 'setup: it has not read yet');

    repo.statusHold = null;
    await tester.tap(find.byKey(const ValueKey('admin-conn-cloud')));
    await tester.pump();
    await tester.pump();

    final n = repo.fetchCalls.length;
    expect(n, greaterThan(f0), reason: 'setup: the new round read');
    expectConn('cloud');

    held.complete(repo.statusResult);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(repo.fetchCalls.length, n, reason: 'the old round adds no read');
    expectConn('cloud');
  });
}

/// Fake repository that allows controlled failures and holds.
class HeldRepo extends FakeAdminRepository {
  Completer<Result<List<AdminRow>>>? fetchHold;
  Result<List<AdminRow>>? fetchFail;
  Result<AdminStatus?>? statusFail;
  Completer<Result<AdminStatus?>>? statusHold;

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
    final h = statusHold;
    if (h != null) {
      statusCalls++;
      return h.future;
    }
    final f = statusFail;
    if (f != null) {
      statusCalls++;
      return Future.value(f);
    }
    return super.status();
  }
}

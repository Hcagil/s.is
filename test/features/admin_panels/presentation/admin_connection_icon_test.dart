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

  // Unmounts the screen so its poll timer is gone before the test ends.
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

  /// The round that fails starts at the next poll; red 20 s after it.
  Future<void> orangeThenRed(WidgetTester t) async {
    await advance(t, 19);
    expectConn('connecting');
    await advance(t, 2);
    expectConn('offline');
  }

  /// Snapshot row helper.
  AdminRow snapRow1() => snapRow(1, 1, cursor: 5, items: [qItem('q1')]);

  /// Dashboard item for test 6.
  final AdminItem dashboardItem = AdminItem(
    id: 'dashboard',
    kind: 'dashboard',
    seq: 1,
    removed: false,
    fields: {'working': [], 'sessions': [], 'stale': true},
  );

  scene('orange while the first round runs, blue when it works', (
    tester,
  ) async {
    repo.fetchHold = Completer();
    await _pump(tester, container);
    expect(repo.fetchCalls, isNotEmpty);
    expect(hasSnap(), isFalse);
    expectConn('connecting');
    repo.fetchHold!.complete(Ok([snapRow1()]));
    repo.fetchHold = null;
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
  });

  scene('blue on all four tabs', (tester) async {
    repo.fetchQueue = [
      [snapRow1()],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
    for (final label in ['Talk', 'Questions', 'Tasks', 'Dashboard']) {
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('admin-bottom-bar')),
          matching: find.text(label),
        ),
      );
      await tester.pump();
      await tester.pump();
      expectConn('cloud');
    }
  });

  scene('red when a fetch fails', (tester) async {
    repo.fetchQueue = [
      [snapRow1()],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
    repo.fetchFail = Err(NetworkFailure('x'));
    await advance(tester, 5);
    expect(failed(), isTrue);
    expectConn('connecting');
    await orangeThenRed(tester);
  });

  scene('red when the status call fails', (tester) async {
    repo.fetchQueue = [
      [snapRow1()],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
    repo.statusFail = Err(NetworkFailure('x'));
    await advance(tester, 5);
    expect(failed(), isTrue);
    expectConn('connecting');
    await orangeThenRed(tester);
  });

  scene('stays red while the next round runs after a failure', (tester) async {
    repo.fetchQueue = [
      [snapRow1()],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('cloud');
    repo.fetchFail = Err(NetworkFailure('x'));
    await advance(tester, 5);
    expect(failed(), isTrue);
    expectConn('connecting');
    await orangeThenRed(tester);
    repo.fetchFail = null;
    repo.fetchHold = Completer();
    final callsBefore = repo.fetchCalls.length;
    await advance(tester, 5);
    expect(repo.fetchCalls.length, callsBefore + 1);
    expectConn('offline');
    repo.fetchHold!.complete(const Ok(<AdminRow>[]));
    repo.fetchHold = null;
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
  });

  scene('red when the very first round fails', (tester) async {
    repo.fetchFail = Err(NetworkFailure('x'));
    await _pump(tester, container);
    expect(failed(), isTrue);
    expectConn('connecting');
    await orangeThenRed(tester);
  });

  scene('a Dashboard marked stale turns the cloud icon red at once', (
    tester,
  ) async {
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dashboardItem]),
      ],
    ];
    await _pump(tester, container);
    expect(hasSnap(), isTrue);
    expectConn('offline');
  });

  // Scene A: after lock and open the icon starts as connecting again
  scene('after lock and open the icon starts as connecting again', (
    tester,
  ) async {
    repo.fetchQueue = [
      [snapRow1()],
    ];
    await _pump(tester, container);
    expectConn('cloud');
    final n = container.read(adminPanelsProvider.notifier);
    n.lock();
    await tester.pump();
    repo.fetchHold = Completer();
    unawaited(n.open('r'));
    await tester.pump();
    await tester.pump();
    expect(repo.fetchHold, isNotNull);
    expectConn('connecting');
    repo.fetchHold!.complete(const Ok(<AdminRow>[]));
    repo.fetchHold = null;
    await tester.pump();
    await tester.pump();
    expectConn('cloud');
  });

  // Scene B: each state has its colour: blue, orange, red
  scene('each state has its colour: blue, orange, red', (tester) async {
    Color? colorOf(String k) =>
        tester.widget<Icon>(find.byKey(ValueKey('admin-conn-$k'))).color;
    repo.fetchHold = Completer();
    await _pump(tester, container);
    expect(colorOf('connecting'), const Color(0xFFE65100));
    repo.fetchHold!.complete(Ok([snapRow1()]));
    repo.fetchHold = null;
    await tester.pump();
    await tester.pump();
    final hsvCloud = HSVColor.fromColor(colorOf('cloud')!);
    expect(hsvCloud.hue, inInclusiveRange(190, 250));
    repo.fetchFail = Err(NetworkFailure('x'));
    await advance(tester, 5);
    expect(colorOf('connecting'), const Color(0xFFE65100));
    await advance(tester, 21);
    final off = colorOf('offline');
    final hue = HSVColor.fromColor(off!).hue;
    expect(hue < 20 || hue > 340, isTrue, reason: 'offline is red');
  });
  for (final b in Brightness.values) {
    scene('connecting orange reads in ${b.name}', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = b;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      repo.fetchHold = Completer();
      await _pump(tester, container, brightness: b);
      final at = find.byKey(const ValueKey('admin-conn-connecting'));
      final theme = Theme.of(tester.element(at));
      expect(theme.brightness, b);
      final icon = tester.widget<Icon>(at).color!;
      expect(
        icon,
        b == Brightness.light ? const Color(0xFFE65100) : Colors.orange,
      );
      final back =
          theme.appBarTheme.backgroundColor ?? theme.scaffoldBackgroundColor;
      final x = icon.computeLuminance() + 0.05;
      final y = back.computeLuminance() + 0.05;
      final contrast = x > y ? x / y : y / x;
      debugPrint(
        'connecting contrast ${b.name}: ${contrast.toStringAsFixed(2)} on $back',
      );
      expect(contrast, greaterThanOrEqualTo(3.0));
    });
  }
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

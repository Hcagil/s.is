import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_dashboard_view.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';

/// Helper to build the widget under test inside a MaterialApp with the
/// required providers and theme.
Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: const AdminDashboardView()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const int t = 1700000000;
  late ProviderContainer container;
  late FakeAdminRepository repo;
  int nowSec = 0;

  setUp(() {
    repo = FakeAdminRepository();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(nowSec * 1000, isUtc: true),
        ),
      ],
    );
  });

  tearDown(() => container.dispose());

  /// Helper to prepare a dashboard snapshot with the given fields.
  Future<void> prepareDashboard(Map<String, Object?> fields) async {
    final dash = AdminItem(
      id: 'dashboard',
      kind: 'dashboard',
      seq: 1,
      removed: false,
      fields: fields,
    );
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash]),
      ],
    ];
    // keep provider alive
    container.listen(adminPanelsProvider, (_, _) {});
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
    expect(container.read(adminPanelsProvider).hasSnapshot, isTrue);
  }

  testWidgets('old feed without eco and focus shows no switches', (
    tester,
  ) async {
    await prepareDashboard({'working': [], 'sessions': [], 'at': t});
    nowSec = t;
    await _pump(tester, container);
    expect(find.byKey(const ValueKey('admin-dash-switch-eco')), findsNothing);
    expect(find.byKey(const ValueKey('admin-dash-switch-focus')), findsNothing);
    expect(find.byKey(const ValueKey('admin-dash-switch-ultra')), findsNothing);
  });

  testWidgets('feed with only eco shows only the eco switch', (tester) async {
    await prepareDashboard({
      'eco': {'mode': 'on'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    expect(find.byKey(const ValueKey('admin-dash-switch-eco')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-dash-switch-focus')), findsNothing);
    expect(find.byKey(const ValueKey('admin-dash-switch-ultra')), findsNothing);
  });

  testWidgets('feed with only focus shows focus and ultra but no eco', (
    tester,
  ) async {
    await prepareDashboard({
      'focus': {'mode': 'focus'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    expect(find.byKey(const ValueKey('admin-dash-switch-eco')), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-dash-switch-focus')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-dash-switch-ultra')),
      findsOneWidget,
    );
  });

  testWidgets('switch values follow the feed: eco on, focus', (tester) async {
    await prepareDashboard({
      'eco': {'mode': 'on'},
      'focus': {'mode': 'focus'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-eco')),
          )
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-focus')),
          )
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-ultra')),
          )
          .selected,
      isFalse,
    );
  });

  testWidgets('switch values follow the feed: eco off, ultra', (tester) async {
    await prepareDashboard({
      'eco': {'mode': 'off'},
      'focus': {'mode': 'ultra'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-eco')),
          )
          .selected,
      isFalse,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-focus')),
          )
          .selected,
      isFalse,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-ultra')),
          )
          .selected,
      isTrue,
    );
  });

  testWidgets('switch values follow the feed: focus normal', (tester) async {
    await prepareDashboard({
      'focus': {'mode': 'normal'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-focus')),
          )
          .selected,
      isFalse,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('admin-dash-switch-ultra')),
          )
          .selected,
      isFalse,
    );
  });

  testWidgets('tapping eco sends the target state and shows it', (
    tester,
  ) async {
    await prepareDashboard({
      'eco': {'mode': 'off'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    final ecoFinder = find.byKey(const ValueKey('admin-dash-switch-eco'));
    await tester.ensureVisible(ecoFinder);
    await tester.tap(ecoFinder);
    await tester.pumpAndSettle();
    expect(repo.sent.length, 1);
    final sent = repo.sent.single;
    expect(sent['kind'], 'switch');
    expect(sent['switch'], 'eco');
    expect(sent['on'], true);
    expect(sent.containsKey('answer_id'), true);
    expect(tester.widget<ChoiceChip>(ecoFinder).selected, isTrue);
  });

  testWidgets('tapping eco while on sends on false', (tester) async {
    await prepareDashboard({
      'eco': {'mode': 'on'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    final ecoFinder = find.byKey(const ValueKey('admin-dash-switch-eco'));
    await tester.ensureVisible(ecoFinder);
    await tester.tap(ecoFinder);
    await tester.pumpAndSettle();
    expect(repo.sent.length, 1);
    final sent = repo.sent.single;
    expect(sent['kind'], 'switch');
    expect(sent['switch'], 'eco');
    expect(sent['on'], false);
    expect(tester.widget<ChoiceChip>(ecoFinder).selected, isFalse);
  });

  testWidgets('tapping ultra sends on true', (tester) async {
    await prepareDashboard({
      'focus': {'mode': 'normal'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    final ultraFinder = find.byKey(const ValueKey('admin-dash-switch-ultra'));
    await tester.ensureVisible(ultraFinder);
    await tester.tap(ultraFinder);
    await tester.pumpAndSettle();
    expect(repo.sent.length, 1);
    final sent = repo.sent.single;
    expect(sent['kind'], 'switch');
    expect(sent['switch'], 'ultra');
    expect(sent['on'], true);
    expect(tester.widget<ChoiceChip>(ultraFinder).selected, isTrue);
  });

  testWidgets('tapping focus while on sends on false', (tester) async {
    await prepareDashboard({
      'focus': {'mode': 'focus'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    final focusFinder = find.byKey(const ValueKey('admin-dash-switch-focus'));
    await tester.ensureVisible(focusFinder);
    await tester.tap(focusFinder);
    await tester.pumpAndSettle();
    expect(repo.sent.length, 1);
    final sent = repo.sent.single;
    expect(sent['kind'], 'switch');
    expect(sent['switch'], 'focus');
    expect(sent['on'], false);
    expect(tester.widget<ChoiceChip>(focusFinder).selected, isFalse);
  });

  testWidgets('send failure shows the notice and the switch goes back', (
    tester,
  ) async {
    await prepareDashboard({
      'eco': {'mode': 'off'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    await _pump(tester, container);
    final ecoFinder = find.byKey(const ValueKey('admin-dash-switch-eco'));
    await tester.ensureVisible(ecoFinder);
    await tester.tap(ecoFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final l = AppLocalizations.of(
      tester.element(find.byType(AdminDashboardView)),
    );
    expect(find.text(l.adminSwitchFailed), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(ecoFinder).selected, isFalse);
  });

  testWidgets('computer rejection puts the switch back', (tester) async {
    await prepareDashboard({
      'eco': {'mode': 'off'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);
    final ecoFinder = find.byKey(const ValueKey('admin-dash-switch-eco'));
    await tester.ensureVisible(ecoFinder);
    await tester.tap(ecoFinder);
    await tester.pumpAndSettle();
    repo.fetchQueue = [
      [
        deltaRow(
          2,
          2,
          cursor: 7,
          results: [AdminAnswerResult(epoch: 1, upSeq: 1, ok: false)],
        ),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(ecoFinder).selected, isFalse);
  });

  testWidgets('stale dashboard shows only the offline text, no switches', (
    tester,
  ) async {
    await prepareDashboard({
      'eco': {'mode': 'on'},
      'focus': {'mode': 'focus'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t + 360;
    await _pump(tester, container);
    final l = AppLocalizations.of(
      tester.element(find.byType(AdminDashboardView)),
    );
    expect(find.byKey(const ValueKey('admin-dash-stale')), findsOneWidget);
    expect(find.text(l.adminDashboardStale), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-dash-switch-eco')), findsNothing);
    expect(find.byKey(const ValueKey('admin-dash-switch-focus')), findsNothing);
    expect(find.byKey(const ValueKey('admin-dash-switch-ultra')), findsNothing);
  });

  testWidgets('the three chips sit in one row in the order Focus, Ultra, Eco', (
    tester,
  ) async {
    await prepareDashboard({
      'eco': {'mode': 'off'},
      'focus': {'mode': 'normal'},
      'working': [],
      'sessions': [],
      'at': t,
    });
    nowSec = t;
    await _pump(tester, container);

    final focusFinder = find.byKey(const ValueKey('admin-dash-switch-focus'));
    final ultraFinder = find.byKey(const ValueKey('admin-dash-switch-ultra'));
    final ecoFinder = find.byKey(const ValueKey('admin-dash-switch-eco'));

    final focusPos = tester.getTopLeft(focusFinder);
    final ultraPos = tester.getTopLeft(ultraFinder);
    final ecoPos = tester.getTopLeft(ecoFinder);

    expect(focusPos.dx, lessThan(ultraPos.dx));
    expect(ultraPos.dx, lessThan(ecoPos.dx));

    final focusDy = tester.getCenter(focusFinder).dy;
    final ultraDy = tester.getCenter(ultraFinder).dy;
    final ecoDy = tester.getCenter(ecoFinder).dy;

    expect((focusDy - ultraDy).abs(), lessThanOrEqualTo(1.0));
    expect((focusDy - ecoDy).abs(), lessThanOrEqualTo(1.0));
  });
}

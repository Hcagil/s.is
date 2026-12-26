import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';

import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/l10n/app_localizations.dart';

/// Helper to build the widget under test inside a MaterialApp with the
/// required providers and theme.  The optional [size] can be used to
/// override the logical size of the view for tests that need a specific
/// screen size.
Future<void> _pump(
  WidgetTester tester,
  ProviderContainer container, {
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  Size? size,
}) async {
  if (size != null) {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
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
  await tester.pumpAndSettle();
}

late ProviderContainer container;
late FakeAdminRepository repo;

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

/// Fixture
Map<String, Object?> dash() => {
  'working': [],
  'stale': false,
  'sessions': [
    {
      'name': 'Session Alpha',
      'ctx': 80,
      'counts': {'running': 1, 'review': 1, 'blocked': 1},
      'rows': [
        {
          'state': 'running',
          'goal': 'Goal running one',
          'name': 'Goal running one',
          'about': 'About Goal running one',
          'waits': '',
        },
        {
          'state': 'review',
          'goal': 'Goal review two',
          'name': 'Goal review two',
          'about': 'About Goal review two',
          'waits': '',
        },
        {
          'state': 'blocked',
          'goal': 'Goal blocked three',
          'name': 'Goal blocked three',
          'about': 'About Goal blocked three',
          'waits': '',
        },
      ],
      'todo': [
        {
          'list': 'List One',
          'open': ['item a', 'item b'],
        },
      ],
    },
  ],
};

/// Helper to open the Tasks page and tap the "All tasks" button.
Future<void> openAllTasks(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byKey(const ValueKey('admin-bottom-bar')),
      matching: find.text('Tasks'),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('Other tasks').first);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    repo = FakeAdminRepository();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      ],
    );
  });

  tearDown(() => container.dispose());

  testWidgets('[Q-M-00754] 1. Dashboard shows no task list initially', (
    tester,
  ) async {
    await prepareDashboard(dash());
    await _pump(tester, container, size: const Size(412, 4000));
    for (final g in [
      'Goal running one',
      'Goal review two',
      'Goal blocked three',
    ]) {
      expect(find.textContaining(g, findRichText: true), findsNothing);
    }
    expect(find.textContaining('item a', findRichText: true), findsNothing);
    expect(
      find.byKey(const ValueKey('admin-dash-tasks-Session Alpha')),
      findsNothing,
    );
  });

  testWidgets(
    '[Q-M-00719] 2. Tasks page has two buttons and shows all goals and todos',
    (tester) async {
      await prepareDashboard(dash());
      await _pump(tester, container, size: const Size(412, 4000));
      await openAllTasks(tester);
      expect(find.text('Waits for you 0'), findsOneWidget);
      expect(find.text('Other tasks 3'), findsOneWidget);
      for (final g in [
        'Goal running one',
        'Goal review two',
        'Goal blocked three',
      ]) {
        expect(find.textContaining(g, findRichText: true), findsOneWidget);
      }
      expect(find.textContaining('item a', findRichText: true), findsOneWidget);
      expect(find.textContaining('item b', findRichText: true), findsOneWidget);
      expect(
        find.textContaining('List One', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    '[Q-M-00719] 3. Tap on a goal opens Task details and back button',
    (tester) async {
      await prepareDashboard(dash());
      await _pump(tester, container, size: const Size(412, 4000));
      await openAllTasks(tester);
      await tester.tap(
        find.textContaining('Goal review two', findRichText: true),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('admin-task-details-back')),
        findsOneWidget,
      );
      expect(
        find.textContaining('About Goal review two', findRichText: true),
        findsOneWidget,
      );
      expect(repo.sent, isEmpty);
      await tester.tap(find.byKey(const ValueKey('admin-task-details-back')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Goal review two', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets('[Q-M-00719] 4. To‑do line is not tappable into Task details', (
    tester,
  ) async {
    await prepareDashboard(dash());
    await _pump(tester, container, size: const Size(412, 4000));
    await openAllTasks(tester);
    await tester.tap(find.textContaining('item a', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-task-details-back')), findsNothing);
  });
}

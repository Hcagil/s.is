import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';

import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_dashboard_view.dart';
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
        home: Scaffold(body: const AdminDashboardView()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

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

  testWidgets('the Dashboard ends with Context size', (tester) async {
    await prepareDashboard({
      'stale': false,
      'working': [
        {
          'kind': 'session',
          'who': 'Session A',
          'doing': 'Editing a file',
          'model': 'model-x',
          'secs': 30,
          'project': 'proj',
        },
      ],
      'usage': {
        'rateLimits': [
          {
            'kind': 'five_hour',
            'percentUsed': 42,
            'resetsAt': '2026-11-15T14:30:00Z',
          },
        ],
      },
      'sessions': [
        {
          'name': 'Session Alpha',
          'ctx': 120,
          'counts': {'running': 1},
          'rows': [],
          'todo': [],
        },
      ],
    });

    // set a tall screen
    tester.view.physicalSize =
        const Size(412, 2400) * tester.view.devicePixelRatio;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _pump(tester, container);

    final contextDy = tester.getTopLeft(find.text('Context size')).dy;
    expect(
      tester.getTopLeft(find.text('AI usage limits')).dy,
      lessThan(contextDy),
    );
    expect(
      tester.getTopLeft(find.textContaining('Editing a file')).dy,
      lessThan(contextDy),
    );

    // nothing but the Context size rows stands under the heading
    for (final e in find.byType(Text).evaluate()) {
      final w = e.widget as Text;
      final data = w.data ?? '';
      final dy = tester.getTopLeft(find.byWidget(w)).dy;
      if (dy > contextDy) {
        expect(
          data.contains('Editing a file') || data == 'AI usage limits',
          isFalse,
          reason: 'Unexpected content below Context size',
        );
      }
    }
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';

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

  // Unmounts the screen so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });
  }

  /// Prepare initial snapshot with the given items.
  Future<void> prepareInitial(List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
  }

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

  /// Helper to get the current scroll offset of a list identified by a key string.
  double offset(WidgetTester t, String key) {
    final sc = find
        .descendant(
          of: find.byKey(PageStorageKey<String>(key)),
          matching: find.byType(Scrollable),
        )
        .first;
    return t.state<ScrollableState>(sc).position.pixels;
  }

  scene('Talk list keeps scroll offset after conversation back', (
    tester,
  ) async {
    final items = List.generate(
      40,
      (i) => AdminItem(
        id: 'c:c${i + 1}',
        kind: 'talk',
        seq: 1,
        removed: false,
        fields: {
          'id': 'c${i + 1}',
          'topic': 'Topic ${i + 1}',
          'at': 1000 + i + 1,
          'unread': false,
          'waiting': 0,
          'conv': true,
        },
      ),
    );
    await prepareInitial(items);
    await _pump(tester, container, size: const Size(400, 600));
    await openTalk(tester);
    await tester.drag(
      find.byKey(const PageStorageKey<String>('admin-talk-list')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    final orig = offset(tester, 'admin-talk-list');
    expect(orig, greaterThan(100));
    final firstTile = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey &&
          (w.key as ValueKey).value.toString().startsWith('admin-conv-tile-'),
    );
    await tester.tap(firstTile.hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-talk-back')));
    await tester.pumpAndSettle();
    final after = offset(tester, 'admin-talk-list');
    expect(after, closeTo(orig, 0.5));
  });

  scene('Cards list keeps scroll offset after card back', (tester) async {
    final items = List.generate(
      40,
      (i) => AdminItem(
        id: 'k:C-${i + 1}',
        kind: 'card',
        seq: 1,
        removed: false,
        fields: {
          'id': 'C-${i + 1}',
          'type': 'rule',
          'state': 'active',
          'one_liner': 'rule ${i + 1}',
        },
      ),
    );
    await prepareInitial(items);
    await _pump(tester, container, size: const Size(400, 600));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Cards'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const PageStorageKey<String>('admin-cards-list')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    final orig = offset(tester, 'admin-cards-list');
    expect(orig, greaterThan(100));
    final firstTile = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey &&
          (w.key as ValueKey).value.toString().startsWith('admin-card-tile-'),
    );
    await tester.tap(firstTile.hitTestable().first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-card-back')));
    await tester.pumpAndSettle();
    final after = offset(tester, 'admin-cards-list');
    expect(after, closeTo(orig, 0.5));
  });

  scene('Tasks list keeps scroll offset after switching tabs', (tester) async {
    final items = List.generate(
      40,
      (i) => AdminItem(
        id: 't:T-${i + 1}',
        kind: 'task',
        seq: 1,
        removed: false,
        fields: {
          'id': 'T-${i + 1}',
          'name': 'Task ${i + 1}',
          'change': 'change ${i + 1}',
        },
      ),
    );
    await prepareInitial(items);
    await _pump(tester, container, size: const Size(400, 600));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Tasks'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const PageStorageKey<String>('admin-tasks-list')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    final orig = offset(tester, 'admin-tasks-list');
    expect(orig, greaterThan(100));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Tasks'),
      ),
    );
    await tester.pumpAndSettle();
    final after = offset(tester, 'admin-tasks-list');
    expect(after, closeTo(orig, 0.5));
  });

  scene('Questions list keeps scroll offset after switching tabs', (
    tester,
  ) async {
    final items = List.generate(
      40,
      (i) => AdminItem(
        id: 'q:Q-${i + 1}',
        kind: 'question',
        seq: 1,
        removed: false,
        fields: {
          'id': 'Q-${i + 1}',
          'question': 'text Q-${i + 1}',
          'answers': ['a', 'b'],
          'topic': 'topic ${i + 1}',
          'sub': '',
        },
      ),
    );
    await prepareInitial(items);
    await _pump(tester, container, size: const Size(400, 600));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Questions'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const PageStorageKey<String>('admin-questions-list')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    final orig = offset(tester, 'admin-questions-list');
    expect(orig, greaterThan(100));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Talk'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text('Questions'),
      ),
    );
    await tester.pumpAndSettle();
    final after = offset(tester, 'admin-questions-list');
    expect(after, closeTo(orig, 0.5));
  });
}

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

  /// Helper to create a conversation item.
  AdminItem convItem({int pinnedAt = 0}) => AdminItem(
    id: 'c:c1',
    kind: 'talk',
    seq: 1,
    removed: false,
    fields: {
      'id': 'c1',
      'topic': 'Topic',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
      'hist_at': 1,
      if (pinnedAt > 0) 'pinned_at': pinnedAt,
    },
  );

  /// Finder for the conversation tile.
  Finder tile = find.byKey(const ValueKey('admin-conv-tile-c1'));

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

  /// Helper to open the long-press menu.
  Future<void> openMenu(WidgetTester tester) async {
    await tester.longPress(tile);
    await tester.pumpAndSettle();
  }

  /// Finder for the rename row inside the menu.
  Finder renameRow = find.byKey(const ValueKey('admin-conv-rename'));

  /// Helper to open the rename dialog.
  Future<void> openDialog(WidgetTester tester) async {
    await prepareInitial([convItem()]);
    await _pump(tester, container);
    await openTalk(tester);
    await openMenu(tester);
    await tester.tap(renameRow);
    await tester.pumpAndSettle();
  }

  /// Helper to type into the field and tap save.
  Future<void> typeAndSave(WidgetTester tester, String text) async {
    await tester.enterText(
      find.byKey(const ValueKey('admin-rename-field')),
      text,
    );
    await tester.tap(find.byKey(const ValueKey('admin-rename-save')));
    await tester.pumpAndSettle();
  }

  scene('menu shows Rename together with Pin and Done', (tester) async {
    await prepareInitial([convItem()]);
    await _pump(tester, container);
    await openTalk(tester);
    await openMenu(tester);
    expect(renameRow, findsOneWidget);
    expect(find.byKey(const ValueKey('admin-conv-pin')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-conv-done')), findsOneWidget);
    expect(
      find.descendant(of: renameRow, matching: find.text('Rename')),
      findsOneWidget,
    );
  });

  scene('dialog opens prefilled with the current title', (tester) async {
    await openDialog(tester);
    expect(find.byKey(const ValueKey('admin-rename-dialog')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('admin-rename-dialog')),
        matching: find.text('Topic'),
      ),
      findsOneWidget,
    );
  });

  scene('empty name shows the error and sends nothing', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, '   ');
    expect(find.byKey(const ValueKey('admin-rename-error')), findsOneWidget);
    expect(find.text('Enter a name'), findsOneWidget);
    expect(repo.sent, isEmpty);
    expect(find.byKey(const ValueKey('admin-rename-dialog')), findsOneWidget);
  });

  scene('exactly 80 characters is accepted', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, 'a' * 80);
    expect(repo.sent.length, 1);
    expect(find.byKey(const ValueKey('admin-rename-error')), findsNothing);
    expect(find.byKey(const ValueKey('admin-rename-dialog')), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });

  scene('81 characters shows the error and sends nothing', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, 'a' * 81);
    expect(find.text('Use at most 80 characters'), findsOneWidget);
    expect(repo.sent, isEmpty);
    expect(find.byKey(const ValueKey('admin-rename-dialog')), findsOneWidget);
  });

  scene('80 code points of 2 UTF-16 units each are accepted', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, '\u{1F600}' * 80);
    expect(repo.sent.length, 1);
    await tester.pump(const Duration(seconds: 31));
  });

  scene('81 code points of 2 UTF-16 units each are refused', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, '\u{1F600}' * 81);
    expect(find.text('Use at most 80 characters'), findsOneWidget);
    expect(repo.sent, isEmpty);
  });

  scene('a line break typed into the field never reaches the note', (
    tester,
  ) async {
    await openDialog(tester);
    await typeAndSave(tester, 'ab\ncd');
    for (final m in repo.sent) {
      expect((m['title'] as String).contains('\n'), isFalse);
    }
    await tester.pump(const Duration(seconds: 31));
  });

  scene('a tab inside shows the one-line error', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, 'ab\tcd');
    expect(find.text('Write the name on one line'), findsOneWidget);
    expect(repo.sent, isEmpty);
  });

  scene('a Unicode line separator inside shows the one-line error', (
    tester,
  ) async {
    await openDialog(tester);
    await typeAndSave(tester, 'ab\u{2028}cd');
    expect(find.text('Write the name on one line'), findsOneWidget);
    expect(repo.sent, isEmpty);
  });

  scene('a trailing line break is trimmed away and accepted', (tester) async {
    await openDialog(tester);
    await typeAndSave(tester, 'ab\n');
    expect(repo.sent.length, 1);
    await tester.pump(const Duration(seconds: 31));
  });

  scene('Cancel sends nothing and closes the dialog', (tester) async {
    await openDialog(tester);
    await tester.tap(find.byKey(const ValueKey('admin-rename-cancel')));
    await tester.pumpAndSettle();
    expect(repo.sent, isEmpty);
    expect(find.byKey(const ValueKey('admin-rename-dialog')), findsNothing);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/core/failure.dart';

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
  final l = lookupAppLocalizations(const Locale('en'));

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

  /// Deliver a result to the repository and refresh the provider.
  Future<void> deliver(WidgetTester tester, AdminAnswerResult r) async {
    repo.fetchQueue = [
      [
        deltaRow(2, 2, cursor: 7, results: [r]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Save without waiting for the result to be processed.
  Future<void> saveNoWait(WidgetTester tester, String text) async {
    await tester.enterText(
      find.byKey(const ValueKey('admin-rename-field')),
      text,
    );
    await tester.tap(find.byKey(const ValueKey('admin-rename-save')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  scene('a valid name sends exactly the rename note, trimmed', (tester) async {
    await openDialog(tester);
    await saveNoWait(tester, '  New name  ');
    expect(repo.sent.length, 1);
    final m = repo.sent.single;
    expect(m.keys.toSet(), {'answer_id', 'kind', 'conv', 'title'});
    expect(m['kind'], 'conv_rename');
    expect(m['conv'], 'c1');
    expect(m['title'], 'New name');
    await tester.pump(const Duration(seconds: 31));
  });

  scene('ok result shows no notice', (tester) async {
    await openDialog(tester);
    await saveNoWait(tester, 'New name');
    await deliver(tester, okResult(1, 1));
    expect(find.text(l.adminTalkRenameRejected), findsNothing);
    expect(find.text(l.adminTalkRenameFailed), findsNothing);
    expect(find.text(l.adminReasonConvMissing), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });

  scene('refusal conv_missing shows the conversation-missing notice', (
    tester,
  ) async {
    await openDialog(tester);
    await saveNoWait(tester, 'New name');
    await deliver(tester, failResult(1, 1, AdminAnswerCode.convMissing));
    expect(find.text(l.adminReasonConvMissing), findsOneWidget);
    expect(find.text(l.adminTalkRenameRejected), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });

  scene('other refusal shows the rejected notice', (tester) async {
    await openDialog(tester);
    await saveNoWait(tester, 'New name');
    await deliver(tester, failResult(1, 1, AdminAnswerCode.notOpen));
    expect(find.text(l.adminTalkRenameRejected), findsOneWidget);
    expect(find.text(l.adminReasonConvMissing), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });

  scene('send failure shows the failed notice', (tester) async {
    await openDialog(tester);
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    await saveNoWait(tester, 'New name');
    expect(find.text(l.adminTalkRenameFailed), findsOneWidget);
    expect(find.text(l.adminTalkRenameRejected), findsNothing);
    await tester.pump(const Duration(seconds: 31));
  });
}

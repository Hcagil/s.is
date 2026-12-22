import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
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
  AdminItem convItem(
    String id, {
    int? histAt,
    int? histN,
    bool? full,
    int? n,
  }) => AdminItem(
    id: 'c:$id',
    kind: 'talk',
    seq: 1,
    removed: false,
    fields: {
      'id': id,
      'topic': 'Topic $id',
      'at': 1000,
      'unread': false,
      'waiting': 0,
      'conv': true,
      'hist_at': ?histAt,
      'hist_n': ?histN,
      'full': ?full,
      'n': ?n,
    },
  );

  /// Helper to create a talk message item.
  AdminItem talkMsg(String conv, String id, {int seq = 2}) => AdminItem(
    id: 'm:$id',
    kind: 'talk',
    seq: seq,
    removed: false,
    fields: {
      'id': id,
      'at': 1000,
      'from': 'manager',
      'text': 'hello $id',
      'conv': conv,
    },
  );

  /// Finder for the conversation tile.
  Finder tileOf(String id) => find.byKey(ValueKey('admin-conv-tile-$id'));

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

  /// Helper to open a conversation.
  Future<void> openConv(WidgetTester tester, String id) async {
    await tester.tap(tileOf(id));
    await tester.pumpAndSettle();
  }

  /// Finder for the loading indicator.
  Finder loading = find.byKey(const ValueKey('admin-talk-history-loading'));

  /// Finder for the older-missing hint.
  Finder older = find.byKey(const ValueKey('admin-talk-older-missing'));

  /// Finder for the truncated hint.
  Finder trunc = find.byKey(const ValueKey('admin-talk-truncated'));

  /// Push a history response into the fake repo.
  Future<void> push(WidgetTester t, List<AdminItem> items, {int n = 2}) async {
    repo.fetchQueue.add([
      snapRow(n, n, snapId: 's$n', cursor: 5 + n, items: items),
    ]);
    await container.read(adminPanelsProvider.notifier).refresh();
    await t.pumpAndSettle();
  }

  scene('opening a conversation without hist_at sends one history request', (
    tester,
  ) async {
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(repo.sent.length, 1);
    final sent = repo.sent.first;
    expect(sent['kind'], 'history');
    expect(sent['conv'], 'c1');
    expect(sent.containsKey('answer_id'), true);
  });

  scene('a conversation with hist_at above 0 sends no history request', (
    tester,
  ) async {
    await prepareInitial([convItem('c1', histAt: 1)]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(repo.sent.isEmpty, true);
    expect(loading, findsNothing);
  });

  scene('history request is not repeated while pending', (tester) async {
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await openConv(tester, 'c1');
    expect(repo.sent.length, 1);
  });

  scene('unknown conversation sends nothing', (tester) async {
    await prepareInitial([convItem('c1', histAt: 1)]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await container.read(adminPanelsProvider.notifier).requestHistory('zz');
    expect(repo.sent.isEmpty, true);
  });

  scene('loading line shows while pending and goes when hist_at grows', (
    tester,
  ) async {
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(loading, findsOneWidget);
    await push(tester, [convItem('c1', histAt: 5, histN: 1, full: true)]);
    expect(loading, findsNothing);
  });

  scene('pending ends after 30 seconds', (tester) async {
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await tester.pump(const Duration(seconds: 29));
    expect(loading, findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(loading, findsNothing);
  });

  scene('a failed history send clears pending', (tester) async {
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(loading, findsNothing);
  });

  scene('older-missing hint shows only when full is false', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 5, histN: 1, full: false),
      talkMsg('c1', 'm1'),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(older, findsOneWidget);
  });

  scene('no older-missing hint when full is true', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 5, histN: 1, full: true),
      talkMsg('c1', 'm1'),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(loading, findsNothing);
    expect(older, findsNothing);
    expect(trunc, findsNothing);
  });

  scene('truncated hint shows when the snapshot is truncated', (tester) async {
    repo.fetchQueue = [
      [
        AdminRow(
          id: 1,
          epoch: 1,
          seq: 1,
          message: AdminSnapshotPart(
            id: 's1',
            part: 1,
            parts: 1,
            cursor: 5,
            truncated: true,
            items: [
              convItem('c1', histAt: 5, histN: 1, full: true),
              talkMsg('c1', 'm1'),
            ],
            results: const [],
          ),
        ),
      ],
    ];
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(trunc, findsOneWidget);
  });

  scene('no truncated hint on a complete snapshot', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 5, histN: 1, full: true),
      talkMsg('c1', 'm1'),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(loading, findsNothing);
    expect(trunc, findsNothing);
  });

  scene('resync keeps older messages', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 5, histN: 3, full: true),
      talkMsg('c1', 'mold', seq: 2),
      talkMsg('c1', 'mnew', seq: 3),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.text('hello mold'), findsOneWidget);
    await push(tester, [
      convItem('c1', histAt: 5, histN: 3, full: true),
      talkMsg('c1', 'mnew', seq: 3),
    ], n: 3);
    expect(find.text('hello mold'), findsOneWidget);
    expect(find.text('hello mnew'), findsOneWidget);
  });

  scene('truncated hint shows when n is above the messages held', (
    tester,
  ) async {
    await prepareInitial([
      convItem('c1', histAt: 5, histN: 1, full: true, n: 3),
      talkMsg('c1', 'm1', seq: 2),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(trunc, findsOneWidget);
    expect(older, findsNothing);
    expect(loading, findsNothing);
  });

  scene('no truncated hint when n equals the messages held', (tester) async {
    await prepareInitial([
      convItem('c1', histAt: 5, histN: 2, full: true, n: 2),
      talkMsg('c1', 'm1', seq: 2),
      talkMsg('c1', 'm2', seq: 3),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(trunc, findsNothing);
  });
}

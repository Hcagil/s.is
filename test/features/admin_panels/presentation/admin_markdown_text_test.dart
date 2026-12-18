import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/presentation/admin_questions_view.dart';
import 'package:sis/features/admin_panels/presentation/admin_tasks_view.dart';
import 'package:sis/features/admin_panels/presentation/admin_cards_view.dart';
import 'package:sis/features/admin_panels/presentation/admin_dashboard_view.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';

/// Builds the widget under test inside a MaterialApp with the required
/// providers and theme.  The optional [size] can be used to override the
/// logical size of the view for tests that need a specific screen size.
Future<void> _pumpView(
  WidgetTester tester,
  ProviderContainer container,
  Widget view,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: view),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Helper to open the Admin Panels route from a base button.
Future<void> _pumpTalk(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: sisTheme(Brightness.light),
        locale: const Locale('en'),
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
      'hist_at': histAt,
      'hist_n': histN,
      'full': full,
      'n': n,
    },
  );

  /// Helper to create a talk message item.
  AdminItem talkMsg(
    String conv,
    String id, {
    int seq = 2,
    String from = 'manager',
  }) => AdminItem(
    id: 'm:$id',
    kind: 'talk',
    seq: seq,
    removed: false,
    fields: {
      'id': id,
      'at': 1000,
      'from': from,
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

  /// Helper to load questions.
  Future<void> loadQuestions(WidgetTester tester, List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
    final ctrl = container.read(adminPanelsProvider.notifier);
    await ctrl.open('reason');
    await ctrl.refresh();
    await _pumpView(tester, container, const AdminQuestionsView());
  }

  /// Helper to prepare cards.
  Future<void> prepareCards(List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
    container.listen(adminPanelsProvider, (_, _) {});
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
  }

  /// Helper to prepare dashboard.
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
    container.listen(adminPanelsProvider, (_, _) {});
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
    expect(container.read(adminPanelsProvider).hasSnapshot, isTrue);
  }

  const md = 'alpha **bold** and `code` beta';

  scene('1 Talk message from manager is formatted', (tester) async {
    await prepareInitial([convItem('c1')]);
    await _pumpTalk(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await tester.pumpAndSettle();
    final msg = talkMsg('c1', 'm1', from: 'manager', seq: 2);
    msg.fields['text'] = md;
    repo.fetchQueue = [
      [
        snapRow(2, 2, cursor: 5, items: [msg]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.textContaining('`', findRichText: true), findsNothing);
    expect(
      find.textContaining('alpha bold and code beta', findRichText: true),
      findsOneWidget,
    );
  });

  scene('2 Talk message from owner is plain', (tester) async {
    await prepareInitial([convItem('c1')]);
    await _pumpTalk(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await tester.pumpAndSettle();
    final msg = talkMsg('c1', 'm1', from: 'owner', seq: 2);
    msg.fields['text'] = md;
    repo.fetchQueue = [
      [
        snapRow(2, 2, cursor: 5, items: [msg]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
    expect(find.textContaining(md, findRichText: true), findsOneWidget);
  });

  scene('3 Question with markdown in question and context', (tester) async {
    final q = AdminItem(
      id: 'q:Q-1',
      kind: 'question',
      seq: 1,
      removed: false,
      fields: {
        'id': 'Q-1',
        'question': md,
        'ctx': 'ctx **bold2** and `code2`',
        'answers': ['a', 'b'],
      },
    );
    await loadQuestions(tester, [q]);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('alpha bold and code beta', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('ctx bold2 and code2', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.textContaining('`', findRichText: true), findsNothing);
  });

  scene('4 Question collapsed shows only first line', (tester) async {
    final q1 = AdminItem(
      id: 'q:Q-1',
      kind: 'question',
      seq: 1,
      removed: false,
      fields: {
        'id': 'Q-1',
        'question': 'first',
        'answers': ['a', 'b'],
      },
    );
    final q2 = AdminItem(
      id: 'q:Q-2',
      kind: 'question',
      seq: 1,
      removed: false,
      fields: {
        'id': 'Q-2',
        'question': md,
        'ctx': 'ctx **bold2**',
        'answers': ['a', 'b'],
      },
    );
    await loadQuestions(tester, [q1, q2]);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(ValueKey('admin-question-header-Q-2')),
        matching: find.textContaining('alpha', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('bold2', findRichText: true), findsNothing);
  });

  scene('5 Task with markdown in change', (tester) async {
    final item = AdminItem(
      id: 't:T-1',
      kind: 'task',
      seq: 1,
      removed: false,
      fields: {'id': 'T-1', 'name': 'Name **keep** `raw`', 'change': md},
    );
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [item]),
      ],
    ];
    container.listen(adminPanelsProvider, (_, _) {});
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
    await _pumpView(tester, container, const AdminTasksView());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('alpha bold and code beta', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Name **keep** `raw`', findRichText: true),
      findsOneWidget,
    );
  });

  scene('6 Card one-liner markdown formatted', (tester) async {
    final card = AdminItem(
      id: 'k:C-1',
      kind: 'card',
      seq: 1,
      removed: false,
      fields: {
        'id': 'C-1',
        'type': 'rule',
        'state': 'active',
        'applies': 'M',
        'one_liner': md,
      },
    );
    await prepareCards([card]);
    await _pumpView(tester, container, const AdminCardsView());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('alpha bold and code beta', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('C-1'), findsWidgets);
  });

  scene('7 Dashboard shows formatted goal and todo', (tester) async {
    final dash = {
      'working': [],
      'stale': false,
      'sessions': [
        {
          'name': 'Session **Alpha**',
          'ctx': 80,
          'counts': {'running': 1, 'review': 0, 'blocked': 0},
          'rows': [
            {'state': 'running', 'goal': 'goal **bold** and `code`'},
          ],
          'todo': [
            {
              'list': 'List One',
              'open': ['item **b** here'],
            },
          ],
        },
      ],
    };
    await prepareDashboard(dash);
    await _pumpView(tester, container, const AdminDashboardView());
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('admin-dash-tasks-Session **Alpha**')),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('goal bold and code', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('item b here', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Session **Alpha**', findRichText: true),
      findsAtLeastNWidgets(1),
    );
  });
}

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

  /// Helper to create a question item.
  AdminItem q(String id, {int seq = 1}) => AdminItem(
    id: 'q:$id',
    kind: 'question',
    seq: seq,
    removed: false,
    fields: {
      'id': id,
      'question': 'text $id',
      'answers': ['a', 'b'],
    },
  );

  /// Helper to create a conversation item.
  AdminItem convItem(String id) => AdminItem(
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
      'hist_at': 1,
    },
  );

  /// Prepare initial snapshot with the given items.
  Future<void> prepareInitial(List<AdminItem> items) async {
    repo.fetchQueue = [
      [snapRow(1, 1, cursor: 5, items: items)],
    ];
  }

  /// Helper to tap a tab by its label.
  Future<void> tapTab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('admin-bottom-bar')),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Finder for the Talk in the Box button.
  Finder talkBtn(String id) => find.byKey(ValueKey('admin-question-talk-$id'));

  /// Collect all Text widget data.
  Set<String> texts() => find
      .byType(Text)
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .toSet();

  int nextRow = 2;
  Future<void> deliver(WidgetTester t, List<AdminAnswerResult> results) async {
    final id = nextRow++;
    repo.fetchQueue = [
      [deltaRow(id, id, cursor: 10 + id, results: results)],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await t.pump();
    await t.pumpAndSettle();
  }

  for (final id in [
    'Q-M-123',
    'Q-M-123456',
    'Q-1',
    'Q-C-00012',
    'xQ-M-00012',
    'Q-M-00012x',
  ]) {
    scene('no Talk in the Box button for question id $id', (tester) async {
      await prepareInitial([q(id)]);
      await _pump(tester, container);
      await tapTab(tester, 'Questions');
      expect(find.byKey(ValueKey('admin-question-header-$id')), findsOneWidget);
      expect(talkBtn(id), findsNothing);
    });
  }

  scene('Talk in the Box button shows for a manager question id', (
    tester,
  ) async {
    await prepareInitial([q('Q-M-00012')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    expect(talkBtn('Q-M-00012'), findsOneWidget);
  });

  scene('tapping Talk in the Box sends talk_about with the question id', (
    tester,
  ) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    final btn = talkBtn('Q-M-00012');
    if (!btn.evaluate().isNotEmpty) {
      await tester.ensureVisible(btn);
    }
    await tester.tap(btn);
    await tester.pump();
    expect(repo.sent.length, 1);
    final sent = repo.sent.first;
    expect(sent['kind'], 'talk_about');
    expect(sent['id'], 'Q-M-00012');
    expect(sent.containsKey('answer_id'), true);
    await tester.pump(adminTalkWait + const Duration(seconds: 10));
  });

  scene('a successful Talk in the Box switches to the Talk tab', (
    tester,
  ) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    // before the result row arrives the app stays on Questions
    expect(talkBtn('Q-M-00012'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsNothing);
    await deliver(tester, [okResult(1, 1)]);
    expect(find.byKey(const ValueKey('admin-bottom-bar')), findsOneWidget);
    expect(talkBtn('Q-M-00012'), findsNothing);
    expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsOneWidget);
    await tester.pump(adminTalkWait + const Duration(seconds: 1));
  });

  scene('a failed Talk in the Box shows a notice and stays on Questions', (
    tester,
  ) async {
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    final before = texts();
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(talkBtn('Q-M-00012'), findsOneWidget);
    expect(texts().difference(before), isNotEmpty);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(texts().difference(before), isEmpty);
  });
}

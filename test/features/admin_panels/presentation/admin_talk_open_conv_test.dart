import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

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

  int nextRow = 2;
  setUp(() {
    repo = FakeAdminRepository();
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
      ],
    );
    nextRow = 2;
  });

  // Unmounts the screen so its poll timer is gone before the test ends.
  void scene(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      await body(tester);
      // let the 30 s wait and the notice timers end before unmounting
      await tester.pump(adminTalkWait + const Duration(seconds: 10));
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
  AdminItem convItem(String id, {int seq = 1}) => AdminItem(
    id: 'c:$id',
    kind: 'talk',
    seq: seq,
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

  // Helper to deliver a delta row with optional items/results.
  Future<void> deliver(
    WidgetTester t, {
    List<AdminAnswerResult> results = const [],
    List<AdminItem> items = const [],
  }) async {
    final id = nextRow++;
    repo.fetchQueue = [
      [deltaRow(id, id, cursor: 10 + id, items: items, results: results)],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await t.pump();
    await t.pumpAndSettle();
  }

  scene('ok with conv in the feed opens that conversation', (tester) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await deliver(
      tester,
      results: [AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c1')],
    );
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    expect(talkBtn('Q-M-00012'), findsNothing);
  });

  scene(
    'ok with conv not yet in the feed shows the Talk list, then opens it when it arrives',
    (tester) async {
      await prepareInitial([q('Q-M-00012'), convItem('c1')]);
      await _pump(tester, container);
      await tapTab(tester, 'Questions');
      await tester.tap(talkBtn('Q-M-00012'));
      await tester.pump();
      await deliver(
        tester,
        results: [AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2')],
      );
      expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
      final c2 = convItem('c2', seq: 2);
      await deliver(tester, items: [c2]);
      expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
      expect(find.text('Topic c2'), findsWidgets);
    },
  );

  scene('ok without conv switches to the Talk list only', (tester) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await deliver(tester, results: [okResult(1, 1)]);
    expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
  });

  scene('ok false shows the failed notice and stays on Questions', (
    tester,
  ) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    final before = texts();
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await deliver(
      tester,
      results: [failResult(1, 1, AdminAnswerCode.badRequest)],
    );
    expect(talkBtn('Q-M-00012'), findsOneWidget);
    expect(texts().difference(before), isNotEmpty);
    expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsNothing);
  });

  scene(
    'no result row in 30 s shows the failed notice and stays on Questions',
    (tester) async {
      await prepareInitial([q('Q-M-00012'), convItem('c1')]);
      await _pump(tester, container);
      await tapTab(tester, 'Questions');
      final before = texts();
      await tester.tap(talkBtn('Q-M-00012'));
      await tester.pump();
      await tester.pump(adminTalkWait + const Duration(seconds: 1));
      expect(talkBtn('Q-M-00012'), findsOneWidget);
      expect(texts().difference(before), isNotEmpty);
      expect(find.byKey(const ValueKey('admin-conv-tile-c1')), findsNothing);
    },
  );

  scene('a conversation that never arrives is not opened after 30 s', (
    tester,
  ) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await deliver(
      tester,
      results: [AdminAnswerResult(epoch: 1, upSeq: 1, ok: true, conv: 'c2')],
    );
    await tester.pump(adminTalkWait + const Duration(seconds: 1));
    final c2 = convItem('c2', seq: 2);
    await deliver(tester, items: [c2]);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
  });

  scene('double tap sends once', (tester) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await tester.tap(talkBtn('Q-M-00012'), warnIfMissed: false);
    await tester.pump();
    expect(repo.sent.length, 1);
    await deliver(
      tester,
      results: [failResult(1, 1, AdminAnswerCode.badRequest)],
    );
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    expect(repo.sent.length, 2);
  });

  scene('after the 30 s timeout a new tap sends again', (tester) async {
    await prepareInitial([q('Q-M-00012'), convItem('c1')]);
    await _pump(tester, container);
    await tapTab(tester, 'Questions');
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    await tester.tap(talkBtn('Q-M-00012'), warnIfMissed: false);
    await tester.pump();
    expect(repo.sent.length, 1);
    await tester.pump(adminTalkWait + const Duration(seconds: 1));
    await tester.tap(talkBtn('Q-M-00012'));
    await tester.pump();
    expect(repo.sent.length, 2);
  });
}

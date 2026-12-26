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

  /// Helper to create a conversation item.
  AdminItem convItem(
    String id, {
    int pinnedAt = 0,
    int doneAt = 0,
    int waiting = 0,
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
      'waiting': waiting,
      'conv': true,
      'hist_at': 1,
      if (pinnedAt > 0) 'pinned_at': pinnedAt,
      if (doneAt > 0) 'done_at': doneAt,
    },
  );

  /// Finder for the conversation tile.
  Finder tileOf(String id) => find.byKey(ValueKey('admin-conv-tile-$id'));

  /// Finder for the pin mark.
  Finder pinMarkOf(String id) => find.byKey(ValueKey('admin-conv-pinmark-$id'));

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

  /// Helper to open the long-press menu of a conversation.
  Future<void> openMenu(WidgetTester tester, String id) async {
    await tester.longPress(tileOf(id));
    await tester.pumpAndSettle();
  }

  /// Helper to open a conversation.
  Future<void> openConv(WidgetTester tester, String id) async {
    await tester.tap(tileOf(id));
    await tester.pumpAndSettle();
  }

  /// Finder for the done button inside the conversation.
  Finder doneButton = find.byKey(const ValueKey('admin-conv-done'));

  /// Localizations helper
  final l = lookupAppLocalizations(const Locale('en'));

  scene('no Done row when no conversation is Done', (tester) async {
    await prepareInitial([convItem('c1'), convItem('c2')]);
    await _pump(tester, container);
    await openTalk(tester);
    expect(find.byKey(const ValueKey('admin-done-header')), findsNothing);
    expect(tileOf('c1'), findsOneWidget);
    expect(tileOf('c2'), findsOneWidget);
  });

  scene('Done row shows the count and starts collapsed', (tester) async {
    await prepareInitial([
      convItem('c1'),
      convItem('c2', doneAt: 500),
      convItem('c3', doneAt: 600),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    final header = find.byKey(const ValueKey('admin-done-header'));
    expect(header, findsOneWidget);
    expect(
      find.descendant(of: header, matching: find.textContaining('2')),
      findsWidgets,
    );
    expect(tileOf('c1'), findsOneWidget);
    expect(tileOf('c2'), findsNothing);
    expect(tileOf('c3'), findsNothing);
  });

  scene('tapping the Done row opens and closes the Done list', (tester) async {
    await prepareInitial([
      convItem('c1'),
      convItem('c2', doneAt: 500),
      convItem('c3', doneAt: 600),
    ]);
    await _pump(tester, container);
    await openTalk(tester);
    final header = find.byKey(const ValueKey('admin-done-header'));
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(tileOf('c2'), findsOneWidget);
    expect(tileOf('c3'), findsOneWidget);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(tileOf('c2'), findsNothing);
    expect(tileOf('c3'), findsNothing);
  });

  scene(
    'a pinned and Done conversation shows only in Done, without the pin mark',
    (tester) async {
      await prepareInitial([
        convItem('c1', pinnedAt: 100, doneAt: 500),
        convItem('c2'),
      ]);
      await _pump(tester, container);
      await openTalk(tester);
      final header = find.byKey(const ValueKey('admin-done-header'));
      expect(header, findsOneWidget);
      expect(tileOf('c1'), findsNothing);
      expect(pinMarkOf('c1'), findsNothing);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(tileOf('c1'), findsOneWidget);
      expect(pinMarkOf('c1'), findsNothing);
    },
  );

  scene('waiting number is yellow', (tester) async {
    await prepareInitial([convItem('c1', waiting: 3)]);
    await _pump(tester, container);
    await openTalk(tester);
    final waitingText = find.descendant(
      of: tileOf('c1'),
      matching: find.text('3'),
    );
    expect(waitingText, findsOneWidget);
    final badge = tester.widget<Badge>(
      find.ancestor(of: waitingText, matching: find.byType(Badge)).first,
    );
    final color = badge.backgroundColor;
    final hsv = HSVColor.fromColor(color!);
    expect(hsv.hue, inInclusiveRange(35, 65));
    expect(hsv.saturation, greaterThan(0.5));
  });

  scene(
    'Done item in the long-press menu sends done true and turns into Reopen',
    (tester) async {
      await prepareInitial([convItem('c1')]);
      await _pump(tester, container);
      await openTalk(tester);
      await openMenu(tester, 'c1');
      final doneBtn = find.descendant(
        of: doneButton,
        matching: find.text(l.adminTalkMarkDone),
      );
      expect(doneBtn, findsOneWidget);
      await tester.tap(doneBtn);
      await tester.pumpAndSettle();
      expect(repo.sent.length, 1);
      final sent = repo.sent.first;
      expect(sent['kind'], 'done');
      expect(sent['conv'], 'c1');
      expect(sent['done'], true);
      expect(sent.containsKey('answer_id'), true);
      expect(tileOf('c1'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('admin-done-header')));
      await tester.pumpAndSettle();
      await openMenu(tester, 'c1');
      final reopenBtn = find.descendant(
        of: doneButton,
        matching: find.text(l.adminTalkReopen),
      );
      expect(reopenBtn, findsOneWidget);
    },
  );

  scene('Reopen from the Done list sends done false', (tester) async {
    await prepareInitial([convItem('c1', doneAt: 500)]);
    await _pump(tester, container);
    await openTalk(tester);
    await tester.tap(find.byKey(const ValueKey('admin-done-header')));
    await tester.pumpAndSettle();
    await openMenu(tester, 'c1');
    final reopenBtn = find.descendant(
      of: doneButton,
      matching: find.text(l.adminTalkReopen),
    );
    expect(reopenBtn, findsOneWidget);
    await tester.tap(reopenBtn);
    await tester.pumpAndSettle();
    expect(repo.sent.last['done'], false);
  });

  scene('Done send failure shows the notice and the button goes back', (
    tester,
  ) async {
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openMenu(tester, 'c1');
    await tester.tap(
      find.descendant(of: doneButton, matching: find.text(l.adminTalkMarkDone)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l.adminTalkDoneFailed), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await openMenu(tester, 'c1');
    final doneBtn = find.descendant(
      of: doneButton,
      matching: find.text(l.adminTalkMarkDone),
    );
    expect(doneBtn, findsOneWidget);
  });

  scene('Reopen send failure shows the notice', (tester) async {
    repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    await prepareInitial([convItem('c1', doneAt: 500)]);
    await _pump(tester, container);
    await openTalk(tester);
    await tester.tap(find.byKey(const ValueKey('admin-done-header')));
    await tester.pumpAndSettle();
    await openMenu(tester, 'c1');
    await tester.tap(
      find.descendant(of: doneButton, matching: find.text(l.adminTalkReopen)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(l.adminTalkReopenFailed), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await openMenu(tester, 'c1');
    final reopenBtn = find.descendant(
      of: doneButton,
      matching: find.text(l.adminTalkReopen),
    );
    expect(reopenBtn, findsOneWidget);
  });

  scene('Done rejected by the computer puts the state back', (tester) async {
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openMenu(tester, 'c1');
    await tester.tap(
      find.descendant(of: doneButton, matching: find.text(l.adminTalkMarkDone)),
    );
    await tester.pumpAndSettle();
    // simulate rejection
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
    await openMenu(tester, 'c1');
    final doneBtn = find.descendant(
      of: doneButton,
      matching: find.text(l.adminTalkMarkDone),
    );
    expect(doneBtn, findsOneWidget);
  });

  scene('old feed without done_at keeps every conversation in the list', (
    tester,
  ) async {
    await prepareInitial([convItem('c1'), convItem('c2')]);
    await _pump(tester, container);
    await openTalk(tester);
    expect(find.byKey(const ValueKey('admin-done-header')), findsNothing);
    expect(tileOf('c1'), findsOneWidget);
    expect(tileOf('c2'), findsOneWidget);
  });

  scene(
    'menu shows Reopen for a done conversation and Unpin for a pinned one',
    (tester) async {
      await prepareInitial([
        convItem('c1', doneAt: 500),
        convItem('c2', pinnedAt: 100),
      ]);
      await _pump(tester, container);
      await openTalk(tester);
      await tester.tap(find.byKey(const ValueKey('admin-done-header')));
      await tester.pumpAndSettle();
      await openMenu(tester, 'c1');
      expect(
        find.descendant(of: doneButton, matching: find.text(l.adminTalkReopen)),
        findsOneWidget,
      );
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();
      await openMenu(tester, 'c2');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('admin-conv-pin')),
          matching: find.text('Unpin'),
        ),
        findsOneWidget,
      );
    },
  );

  scene('short tap opens the conversation without Done button or menu', (
    tester,
  ) async {
    await prepareInitial([convItem('c1')]);
    await _pump(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-conv-menu')), findsNothing);
    expect(doneButton, findsNothing);
  });
}

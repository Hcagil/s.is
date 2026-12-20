import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';
import 'package:sis/features/admin_panels/application/admin_entry_provider.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/home/presentation/home_screen.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  // Helper to collect all Text data inside a widget of a given type.
  Future<Set<String>> dialogTexts(WidgetTester tester, Locale locale) async {
    await rig.open(tester, locale: locale);
    await rig.tapTab(tester, 'Talk');
    // long press the conversation tile
    await tester.longPress(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await tester.pumpAndSettle();
    // tap rename
    await tester.tap(find.byKey(const ValueKey('admin-conv-rename')));
    await tester.pumpAndSettle();
    final texts = <String>{};
    final finder = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(Text),
    );
    for (final element in finder.evaluate()) {
      final widget = element.widget;
      if (widget is Text && widget.data != null) {
        texts.add(widget.data!);
      }
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    return texts;
  }

  AdminItem cardItem() => AdminItem(
    id: 'k:c1',
    kind: 'card',
    seq: 1,
    removed: false,
    fields: {'id': 'c1', 'title': 'Card one'},
  );

  final seen = <String, Set<String>>{};

  rig.scene('a Turkish app shows Admin Panels in English', (tester) async {
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, locale: const Locale('tr'));
    expect(find.text('Questions'), findsWidgets);
    expect(find.text('Send'), findsOneWidget);
    expect(find.text('Gönder'), findsNothing);
    expect(find.text('Sorular'), findsNothing);
    await rig.openRow(tester, 'Q-1');
    expect(find.text('1 of 1'), findsOneWidget);
  });

  rig.scene('the rename dialog is English under a Turkish app', (tester) async {
    rig.load([rig.q('Q-1', at: 1), rig.convItem('c1')]);
    seen['tr'] = await dialogTexts(tester, const Locale('tr'));
  });

  rig.scene('the rename dialog is English under an English app', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 1), rig.convItem('c1')]);
    seen['en'] = await dialogTexts(tester, const Locale('en'));
  });

  rig.scene('rename dialog texts match between locales', (tester) async {
    expect(seen['tr']!.isNotEmpty, true);
    expect(seen['en']!.isNotEmpty, true);
    expect(seen['tr'], equals(seen['en']));
  });

  rig.scene('the cards filter sheet is English under a Turkish app', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 1), cardItem()]);
    await rig.open(tester, locale: const Locale('tr'));
    await rig.tapTab(tester, 'Cards');
    await tester.tap(find.byKey(const ValueKey('admin-cards-filter-button')));
    await tester.pumpAndSettle();
    final texts = <String>{};
    final finder = find.descendant(
      of: find.byKey(const ValueKey('admin-cards-filter-sheet')),
      matching: find.byType(Text),
    );
    for (final element in finder.evaluate()) {
      final widget = element.widget;
      if (widget is Text && widget.data != null) {
        texts.add(widget.data!);
      }
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    seen['tr'] = texts;
  });

  rig.scene('the cards filter sheet is English under an English app', (
    tester,
  ) async {
    rig.load([rig.q('Q-1', at: 1), cardItem()]);
    await rig.open(tester, locale: const Locale('en'));
    await rig.tapTab(tester, 'Cards');
    await tester.tap(find.byKey(const ValueKey('admin-cards-filter-button')));
    await tester.pumpAndSettle();
    final texts = <String>{};
    final finder = find.descendant(
      of: find.byKey(const ValueKey('admin-cards-filter-sheet')),
      matching: find.byType(Text),
    );
    for (final element in finder.evaluate()) {
      final widget = element.widget;
      if (widget is Text && widget.data != null) {
        texts.add(widget.data!);
      }
    }
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    seen['en'] = texts;
  });

  rig.scene('cards filter sheet texts match between locales', (tester) async {
    expect(seen['tr']!.isNotEmpty, true);
    expect(seen['en']!.isNotEmpty, true);
    expect(seen['tr'], equals(seen['en']));
  });

  Future<Set<String>> notificationTexts(WidgetTester tester, Locale loc) async {
    rig.load([rig.q('Q-1', at: 1), rig.convItem('c-41')]);
    final c = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(rig.repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminDraftStoreProvider.overrideWithValue(rig.spy),
        adminSeenStoreProvider.overrideWithValue(rig.seen),
        adminEntryProvider.overrideWith((ref) async => true),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          locale: loc,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (ctx, ref, _) => Scaffold(
              body: ElevatedButton(
                key: const ValueKey('notif-tap'),
                onPressed: () => openFromNotification(ctx, ref, 'admin:c-41'),
                child: const Text('Base'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('notif-tap')));
    // no pumpAndSettle: the panels' progress line animates
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final texts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data)
        .whereType<String>()
        .toSet();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    c.dispose();
    return texts;
  }

  rig.scene('notification route, Turkish app', (tester) async {
    seen['n-tr'] = await notificationTexts(tester, const Locale('tr'));
  });
  rig.scene('notification route, English app', (tester) async {
    seen['n-en'] = await notificationTexts(tester, const Locale('en'));
  });
  rig.scene('a notification tap opens Admin Panels in English', (tester) async {
    expect(seen['n-en'], contains('Talk'));
    expect(seen['n-tr'], equals(seen['n-en']));
  });
}

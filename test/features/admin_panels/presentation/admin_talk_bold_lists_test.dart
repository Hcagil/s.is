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

  /// Unmounts the screen so its poll timer is gone before the test ends.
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

  const para = "You're right: a file in the app is easier to share.";
  const l1 =
      "1. **A Share button (my recommendation):** Android's own menu. From there you pick the app.";
  const l2 = '2. **A Save button:** puts the file in Downloads.';
  const l3 = '3. **Both buttons.**';
  const l4 = '4. **Something else:** write what you meant.';
  const b1 = '- **Merged:** text';

  /// Collects all bold text from a RichText or SelectableText.
  void collectBold(InlineSpan span, FontWeight? inherited, StringBuffer out) {
    if (span is! TextSpan) return;
    final w = span.style?.fontWeight ?? inherited;
    if (w != null && w.value >= FontWeight.w600.value && span.text != null) {
      out.write(span.text);
    }
    for (final c in span.children ?? const <InlineSpan>[]) {
      collectBold(c, w, out);
    }
  }

  String boldText(WidgetTester tester) {
    final out = StringBuffer();
    for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
      collectBold(r.text, null, out);
      out.write('\n');
    }
    for (final s in tester.widgetList<SelectableText>(
      find.byType(SelectableText),
    )) {
      final t = s.textSpan;
      if (t != null) collectBold(t, null, out);
      out.write('\n');
    }
    return out.toString();
  }

  /// Shows a manager message with the given text.
  Future<void> showMessage(WidgetTester tester, String text) async {
    await prepareInitial([convItem('c1')]);
    await _pumpTalk(tester, container);
    await openTalk(tester);
    await openConv(tester, 'c1');
    await tester.pumpAndSettle();
    final msg = talkMsg('c1', 'm1', from: 'manager', seq: 2);
    msg.fields['text'] = text;
    repo.fetchQueue = [
      [
        snapRow(2, 2, cursor: 5, items: [msg]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).refresh();
    await tester.pumpAndSettle();
    await tester.pumpAndSettle(); // refresh
  }

  scene('owner message: numbered list with blank line', (tester) async {
    final text = [para, '', l1, l2, l3, l4].join('\n');
    await showMessage(tester, text);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('A Share button (my recommendation):'));
    expect(bold, contains('A Save button:'));
    expect(bold, contains('Both buttons.'));
    expect(bold, contains('Something else:'));
    expect(
      find.textContaining("Android's own menu.", findRichText: true),
      findsOneWidget,
    );
  });

  scene('owner message: numbered list without blank line', (tester) async {
    final text = [para, l1, l2, l3, l4].join('\n');
    await showMessage(tester, text);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('A Share button (my recommendation):'));
    expect(bold, contains('A Save button:'));
    expect(bold, contains('Both buttons.'));
    expect(bold, contains('Something else:'));
    expect(
      find.textContaining("Android's own menu.", findRichText: true),
      findsOneWidget,
    );
  });

  scene('bullet line with bold label', (tester) async {
    final text = [para, '', b1].join('\n');
    await showMessage(tester, text);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('Merged:'));
  });

  scene('single line l1', (tester) async {
    await showMessage(tester, l1);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('A Share button (my recommendation):'));
  });

  scene('single line l2', (tester) async {
    await showMessage(tester, l2);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('A Save button:'));
  });

  scene('single line l3', (tester) async {
    await showMessage(tester, l3);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('Both buttons.'));
  });

  scene('single line l4', (tester) async {
    await showMessage(tester, l4);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('Something else:'));
  });

  scene('single line b1', (tester) async {
    await showMessage(tester, b1);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    final bold = boldText(tester);
    expect(bold, contains('Merged:'));
  });
}

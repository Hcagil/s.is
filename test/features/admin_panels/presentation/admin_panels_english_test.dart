import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}

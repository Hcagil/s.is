// Contract: the same notice again (same words AND same kind, success or error)
// while it is on the screen or already waiting is NOT put in the line;
// the one on the screen starts its time again.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/notice.dart';

import '../support/sis_ui.dart' show notice;

/// One button per entry; a tap shows all its messages at the same moment.
Widget screen(List<List<dynamic>> buttons) => MaterialApp(
  home: Scaffold(
    appBar: AppBar(title: const Text('Chats')),
    body: Builder(
      builder: (context) => Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (final (i, entry) in buttons.indexed)
            TextButton(
              key: ValueKey('show-$i'),
              onPressed: () {
                final message = entry[0] as String;
                final isError = entry[1] as bool;
                showSisNotice(context, message, isError: isError);
              },
              child: Text('Button $i'),
            ),
        ],
      ),
    ),
  ),
);

Future<void> tap(WidgetTester t, int button) async {
  await t.tap(find.byKey(ValueKey('show-$button')));
  await t.pump();
}

/// What is on screen for the next [ms], in tenths of a second per message,
/// in the order the messages came.
Future<Map<String, int>> film(WidgetTester t, int ms) async {
  final seen = <String, int>{};
  for (var i = 0; i < ms ~/ 100; i++) {
    await t.pump(const Duration(milliseconds: 100));
    for (final n in t.widgetList<SisNotice>(notice)) {
      seen.update(n.message, (x) => x + 1, ifAbsent: () => 1);
    }
  }
  return seen;
}

/// Sequence of messages shown over time, without consecutive duplicates.
Future<List<String>> story(WidgetTester t, int ms) async {
  final seen = <String>[];
  String? last;
  for (var i = 0; i < ms ~/ 100; i++) {
    await t.pump(const Duration(milliseconds: 100));
    for (final n in t.widgetList<SisNotice>(notice)) {
      if (n.message != last) {
        seen.add(n.message);
        last = n.message;
      }
    }
  }
  return seen;
}

void main() {
  testWidgets(
    'the same notice tapped five times: one notice, gone its normal time after the last tap',
    (WidgetTester t) async {
      await t.pumpWidget(
        screen([
          ['Copied', false],
        ]),
      );
      await tap(t, 0);
      final normal = (await film(t, 8000))['Copied']!;
      expect(notice, findsNothing);
      for (var i = 0; i < 5; i++) {
        await tap(t, 0);
        if (i < 4) await film(t, 300);
      }
      final after = (await film(t, 8000))['Copied'] ?? 0;
      expect(
        after,
        closeTo(normal, 2),
        reason: 'normal $normal tenths, after the last tap $after',
      );
      expect(notice, findsNothing);
    },
  );

  testWidgets('another notice in between still comes once', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      screen([
        ['Copied', false],
        ['Other', false],
      ]),
    );
    await tap(t, 0);
    await tap(t, 1);
    await tap(t, 0);
    await tap(t, 0);
    await tap(t, 1);
    final seen = await story(t, 12000);
    expect(seen, ['Copied', 'Other']);
    expect(notice, findsNothing);
  });

  testWidgets('the same words as an error is another notice', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      screen([
        ['Sent', false],
        ['Sent', true],
      ]),
    );
    await tap(t, 0);
    await tap(t, 1);
    final kinds = <bool>{};
    for (var i = 0; i < 120; i++) {
      await t.pump(const Duration(milliseconds: 100));
      for (final n in t.widgetList<SisNotice>(notice)) {
        kinds.add(n.isError);
      }
    }
    expect(kinds, {false, true});
    expect(notice, findsNothing);
  });
}

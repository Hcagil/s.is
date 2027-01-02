// Two notices at the same moment: the first stays at least two seconds, then
// the next one comes, none is lost. After those two seconds a new one
// replaces the old at once. More than two wait in order.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/notice.dart';

import '../support/sis_ui.dart' show notice;

/// Long to read: it would stay for many seconds if nothing followed.
const long =
    'A long first notice that takes many seconds to read when nothing else '
    'follows it, with some more words so that it surely stays that long';

/// One button per entry; a tap shows all its messages at the same moment.
Widget screen(List<List<String>> buttons) => MaterialApp(
  home: Scaffold(
    appBar: AppBar(title: const Text('Chats')),
    body: Builder(
      builder: (context) => Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (final (i, messages) in buttons.indexed)
            TextButton(
              key: ValueKey('show-$i'),
              onPressed: () {
                for (final m in messages) {
                  showSisNotice(context, m);
                }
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

/// What is on screen for the next [ms], in tenths of a second per message, in
/// the order the messages came.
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

void main() {
  testWidgets(
    'two at the same moment: the first stays two seconds, then the next one comes',
    (WidgetTester t) async {
      await t.pumpWidget(
        screen([
          [long, 'Second'],
        ]),
      );
      await tap(t, 0);
      final first = await film(t, 1800);
      expect(first.keys, [long], reason: 'the first was replaced too early');
      final then = await film(t, 1000);
      expect(
        then.keys,
        contains('Second'),
        reason: 'the next one has to wait too long',
      );
      expect((await film(t, 300)).keys, ['Second']);
      final rest = await film(t, 6000);
      expect(
        then['Second']! + 3 + (rest['Second'] ?? 0),
        greaterThanOrEqualTo(18),
        reason: 'the second was gone too early',
      );
      expect(notice, findsNothing, reason: 'it never goes');
    },
  );

  testWidgets(
    'the next one comes half a second later: the first still has its two seconds',
    (WidgetTester t) async {
      await t.pumpWidget(
        screen([
          [long],
          ['Second'],
        ]),
      );
      await tap(t, 0);
      await film(t, 500);
      await tap(t, 1);
      expect((await film(t, 1300)).keys, [
        long,
      ], reason: 'the first was replaced too early');
      expect((await film(t, 1000)).keys, contains('Second'));
      await film(t, 6000);
      expect(notice, findsNothing);
    },
  );

  testWidgets('after two seconds a new one replaces the old at once', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      screen([
        [long],
        ['Second'],
      ]),
    );
    await tap(t, 0);
    expect((await film(t, 2500)).keys, [
      long,
    ], reason: 'fixture: still being read');
    await tap(t, 1);
    expect(
      (await film(t, 600)).keys,
      contains('Second'),
      reason: 'it did not come at once',
    );
    expect((await film(t, 300)).keys, ['Second']);
    await film(t, 6000);
    expect(notice, findsNothing);
  });

  testWidgets('three at the same moment: all are seen, in order', (
    WidgetTester t,
  ) async {
    await t.pumpWidget(
      screen([
        ['First', 'Second', 'Third'],
      ]),
    );
    await tap(t, 0);
    final seen = await film(t, 12000);
    expect(seen.keys, ['First', 'Second', 'Third']);
    for (final n in seen.values) {
      expect(n, greaterThanOrEqualTo(18), reason: '$seen');
    }
    expect(notice, findsNothing);
  });
}

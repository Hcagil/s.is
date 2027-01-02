import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/delivery_tick.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/delivery.dart';
import 'package:sis/features/chat/domain/read_marks.dart';

import '../../support/fakes.dart';
import 'chat_gap_screen_rig.dart';

Future<(int, Map<int, double>)> readUp(WidgetTester t, {ChatFake? fake}) async {
  await openChat(t, fake: fake);
  await scrollUp(t);
  final seen = place(t).keys.toList()..sort();
  final i = seen[seen.length ~/ 2];
  return (i, place(t)..remove(i));
}

Message changed(
  int i, {
  String? body,
  String sender = 'u2',
  LinkPreview? card,
}) => Message(
  id: 'c1-$i',
  conversationId: 'c1',
  senderId: sender,
  body: body ?? 'hay $i',
  createdAt: row(i).createdAt,
  linkPreview: card,
);

/// A changed row may grow or shrink: the rows on one side of it must not move,
/// and nobody is pulled to the bottom.
void expectStill(int i, Map<int, double> before, WidgetTester t) {
  final after = place(t);
  bool stayed(bool Function(int) side) {
    final rows = before.entries.where((e) => side(e.key)).toList();
    return rows.isNotEmpty &&
        rows.every(
          (e) => after[e.key] != null && (after[e.key]! - e.value).abs() <= 1,
        );
  }

  expect(
    stayed((k) => k < i) || stayed((k) => k > i),
    isTrue,
    reason: 'the list moved: $before -> $after',
  );
  expect(shown().last, 119, reason: 'still standing');
  expect(up(t), greaterThan(1000), reason: 'pulled to the bottom');
}

void main() {
  testWidgets('a late-opened text shows at once', (WidgetTester t) async {
    final (i, before) = await readUp(t);
    chat.deliver(changed(i, body: 'opened text'));
    await still(t);
    expect(find.text('opened text', findRichText: true), findsOneWidget);
    expectStill(i, before, t);
  });

  testWidgets('a late link preview shows at once', (WidgetTester t) async {
    final (i, before) = await readUp(t);
    chat.deliver(
      changed(
        i,
        card: LinkPreview(
          url: Uri.parse('https://example.test/a'),
          title: 'A page',
        ),
      ),
    );
    await still(t);
    expect(find.text('A page'), findsOneWidget);
    expectStill(i, before, t);
  });

  testWidgets('an own row update shows at once and pulls nobody down', (
    WidgetTester t,
  ) async {
    final (i, before) = await readUp(t);
    // The row is already mine; the second delivery is an update of it.
    chat.deliver(changed(i, sender: 'u1', body: 'mine before'));
    await still(t);
    chat.deliver(changed(i, sender: 'u1', body: 'mine now'));
    await still(t);
    expect(find.text('mine now', findRichText: true), findsOneWidget);
    expectStill(i, before, t);
  });

  testWidgets('a read tick shows at once', (WidgetTester t) async {
    final (i, before) = await readUp(
      t,
      // The other member's mark is known from the start, nothing read yet.
      fake: ChatFake()
        ..readMarksData['c1'] = [const ReadMark(userId: 'u2', shares: true)],
    );
    chat.deliver(changed(i, sender: 'u1'));
    await still(t);
    final tick = find.byKey(ValueKey('tick-c1-$i'));
    expect(t.widget<DeliveryTick>(tick).delivery, isNot(Delivery.read));
    chat.deliverRead(
      'c1',
      ReadMark(userId: 'u2', shares: true, readAt: DateTime.now().toUtc()),
    );
    await still(t);
    expect(t.widget<DeliveryTick>(tick).delivery, Delivery.read);
    expectStill(i, before, t);
  });

  testWidgets('a late-opened text shows at once also during a rebuild', (
    WidgetTester t,
  ) async {
    final (i, before) = await readUp(t);
    chat.history['c1'] = rows(121);
    chat.holdMessages();
    messages().catchUp();
    await still(t);
    chat.deliver(changed(i, body: 'opened text'));
    await still(t);
    expect(
      find.text('opened text', findRichText: true),
      findsOneWidget,
      reason: 'while loading',
    );
    chat.releaseMessages();
    await still(t);
    await still(t);
    expect(
      find.text('opened text', findRichText: true),
      findsOneWidget,
      reason: 'after loading',
    );
    expectStill(i, before, t);
  });

  testWidgets('a late link preview also during a rebuild', (
    WidgetTester t,
  ) async {
    final (i, before) = await readUp(t);
    chat.history['c1'] = rows(121);
    chat.holdMessages();
    messages().catchUp();
    await still(t);
    chat.deliver(
      changed(
        i,
        card: LinkPreview(
          url: Uri.parse('https://example.test/a'),
          title: 'A page',
        ),
      ),
    );
    await still(t);
    expect(find.text('A page'), findsOneWidget, reason: 'while loading');
    chat.releaseMessages();
    await still(t);
    await still(t);
    expect(find.text('A page'), findsOneWidget, reason: 'after loading');
    expectStill(i, before, t);
  });

  testWidgets('an own row update during a rebuild pulls nobody down', (
    WidgetTester t,
  ) async {
    final (i, before) = await readUp(t);
    // The row is already mine; the second delivery is an update of it.
    chat.deliver(changed(i, sender: 'u1', body: 'mine before'));
    await still(t);
    chat.history['c1'] = rows(121);
    chat.holdMessages();
    messages().catchUp();
    await still(t);
    chat.deliver(changed(i, sender: 'u1', body: 'mine now'));
    await still(t);
    expect(
      find.text('mine now', findRichText: true),
      findsOneWidget,
      reason: 'while loading',
    );
    chat.releaseMessages();
    await still(t);
    await still(t);
    expect(
      find.text('mine now', findRichText: true),
      findsOneWidget,
      reason: 'after loading',
    );
    expectStill(i, before, t);
  });
}

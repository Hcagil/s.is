// Tests that after jumping to a search hit the member scrolls to the exact
// bottom before the last newer page is loaded, the page loads and the newest
// messages are marked read and the unread counter goes to zero.

import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/offline_app.dart' show hop, until;
import 'chat_gap_screen_rig.dart' show list, up;
import 'read_above_rig.dart';

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  bool jumped(WidgetTester t) =>
      app(t).read(messagesProvider.notifier).isJumped;

  int pages() => chat.calls.where((x) => x.startsWith('around:c1')).length;

  late Message newest;

  Future<void> atTheHit(WidgetTester t, {bool waiting = true}) async {
    await runApp(t);
    await openByTap(t);
    expect(server.unread, 0, reason: 'fixture: all read');
    // fill the phone store with server rows
    var filled = false;
    unawaited(
      app(t)
          .read(messageStoreProvider)
          .upsertAll(server.rows)
          .then((_) => filled = true),
    );
    await until(t, 'the whole history on the phone', () async => filled);
    await t.tap(byKey('chat-search-button'));
    await hop(t);
    await t.enterText(
      find.descendant(
        of: byKey('chat-search-field'),
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
      'needle',
    );
    await until(t, 'the search hit', () async => loaded(t).contains('c1-10'));
    expect(
      loaded(t),
      isNot(contains('c1-119')),
      reason: 'fixture: a window in the middle',
    );
    if (!waiting) return;
    newest = await arrives(t, 'fresh one');
    expect(server.unread, 1, reason: 'fixture: unread');
  }

  Future<void> toBottom(WidgetTester t) async {
    for (var i = 0; i < 100 && up(t) > 0; i++) {
      await t.drag(list(), const Offset(0, -300));
      await t.pump();
    }
    await hop(t);
  }

  Future<void> bottomBeforeTheLastPage(
    WidgetTester t, {
    bool arrivesNow = false,
  }) async {
    final told = server.told;
    final asked = pages();
    var hold = chat.holdAround();
    for (var round = 0; round < 10; round++) {
      await toBottom(t);
      expect(up(t), 0, reason: 'fixture: at the exact bottom');
      expect(
        jumped(t),
        isTrue,
        reason: 'fixture: the newer page is not loaded',
      );
      expect(
        pages(),
        greaterThan(asked + round),
        reason: 'fixture: the newer page was asked',
      );
      if (arrivesNow && int.parse(loaded(t).last.substring(3)) >= 69) {
        newest = await arrives(t, 'fresh one');
        expect(server.unread, 1, reason: 'fixture: unread');
        expect(jumped(t), isTrue, reason: 'fixture: the page is still out');
      }
      expect(
        server.told,
        told,
        reason: 'fixture: nothing read before the page',
      );
      final next = chat.holdAround();
      hold.complete();
      await hop(t);
      await hop(t);
      if (!jumped(t)) return;
      hold = next;
    }
    fail('fixture: the last page never came');
  }

  testWidgets(
    'at the exact bottom before the last page: what he then sees is read, the number goes',
    (t) async {
      await atTheHit(t);
      final told = server.told;
      await bottomBeforeTheLastPage(t);
      expect(up(t), 0, reason: 'fixture: he stands at the bottom');
      expect(
        loaded(t).last,
        newest.id,
        reason: 'fixture: the newest is loaded',
      );
      expect(
        find.text('fresh one', findRichText: true).hitTestable(),
        findsOneWidget,
        reason: 'fixture: he sees it',
      );
      await hop(t);
      expect(server.told, told + 1, reason: '"read" went out once');
      expect(server.unread, 0);
      await leave(t);
      expect(number(t), 0, reason: 'the number in the list');
      await endApp(t);
    },
  );

  testWidgets('the same with one more small scroll: read', (t) async {
    await atTheHit(t);
    await bottomBeforeTheLastPage(t);
    await t.drag(list(), const Offset(0, 60));
    await hop(t);
    await toBottom(t);
    expect(up(t), 0, reason: 'fixture: he stands at the bottom');
    expect(server.unread, 0);
    await leave(t);
    expect(number(t), 0);
    await endApp(t);
  });

  testWidgets(
    'a message that arrives while the last page is loading at the exact bottom: shown and read, the number goes',
    (t) async {
      await atTheHit(t, waiting: false);
      final told = server.told;
      await bottomBeforeTheLastPage(t, arrivesNow: true);
      expect(up(t), 0, reason: 'fixture: he stands at the bottom');
      expect(jumped(t), isFalse, reason: 'fixture: the last page is loaded');
      await hop(t);
      expect(
        loaded(t).last,
        newest.id,
        reason: 'the new message is shown at the bottom',
      );
      expect(
        find.text('fresh one', findRichText: true).hitTestable(),
        findsOneWidget,
        reason: 'he sees it',
      );
      expect(server.told, told + 1, reason: '"read" went out once');
      expect(server.unread, 0);
      await leave(t);
      expect(number(t), 0, reason: 'the number in the list');
      await endApp(t);
    },
  );
}

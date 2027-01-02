// test/features/chat/slow_read_and_leave_test.dart
import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/offline_app.dart';
import 'read_above_rig.dart';

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  Finder list() => find
      .descendant(
        of: find.byType(MessageScreen),
        matching: find.byType(Scrollable),
      )
      .first;

  bool onScreen(WidgetTester t, String body) {
    final f = find.descendant(
      of: find.byType(MessageScreen),
      matching: find.text(body, findRichText: true),
    );
    if (f.evaluate().isEmpty) return false;
    final r = t.getRect(f.first);
    final v = t.getRect(list());
    return r.top >= v.top - 1 && r.bottom <= v.bottom + 1;
  }

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await hop(t);
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openWithSlowRead(WidgetTester t) async {
    await t.tap(byKey('conversation-c1'));
    await until(
      t,
      'the open chat',
      () async =>
          find.byType(MessageScreen).evaluate().isNotEmpty &&
          loaded(t).isNotEmpty,
    );
    chat.holdMessages();
    chat.confirmSubscription();
    await frames(t);
  }

  Future<void> reopenWithSlowFirstRead(WidgetTester t) async {
    await openByTap(t);
    await leave(t);
    for (var i = 0; i < 3; i++) {
      await arrives(t, 'unread $i');
    }
    final asked = chat.calls.where((c) => c == 'messages:c1').length;
    chat.holdMessages();
    await t.tap(byKey('conversation-c1'));
    await until(
      t,
      'the composer',
      () async => byKey('composer-field').evaluate().isNotEmpty,
    );
    await frames(t);
    expect(
      chat.calls.where((c) => c == 'messages:c1').length,
      greaterThan(asked),
      reason: 'fixture: the opening read is waiting',
    );
    expect(
      t.state<ScrollableState>(list()).position.maxScrollExtent,
      greaterThan(0),
      reason: 'fixture: the chat is longer than the screen',
    );
  }

  Future<void> sendNow(WidgetTester t, String body) async {
    await t.enterText(byKey('composer-field'), body);
    await t.pump();
    await t.tap(byKey('composer-send'));
    await frames(t);
  }

  group('a slow answer to the message read', () {
    final cases = [
      ('a long chat, 1.5 s', 120, 1500),
      ('a long chat, 3 s', 120, 3000),
      ('a short chat, 1.5 s', 30, 1500),
      ('a short chat, 3 s', 30, 3000),
    ];
    for (final (name, keep, ms) in cases) {
      testWidgets(
        '$name: his own message is on the screen at once and stays when the answer arrives',
        (WidgetTester t) async {
          server.rows.removeRange(0, server.rows.length - keep);
          server.readRows = server.rows.length;
          await runApp(t);
          await reopenWithSlowFirstRead(t);
          await sendNow(t, 'my own words');
          expect(
            onScreen(t, 'my own words'),
            isTrue,
            reason: 'not on screen at once',
          );
          await t.pump(Duration(milliseconds: ms));
          chat.releaseMessages();
          await frames(t);
          expect(
            onScreen(t, 'my own words'),
            isTrue,
            reason: 'gone when the read answered',
          );
          await t.pump(const Duration(seconds: 10));
          await frames(t);
          expect(
            onScreen(t, 'my own words'),
            isTrue,
            reason: 'still gone 10 s later',
          );
        },
      );
    }
  });

  testWidgets(
    'somebody reading further up is not moved by other people\'s messages and a late read answer',
    (WidgetTester t) async {
      server.readRows = server.rows.length - 3;
      await runApp(t);
      await openWithSlowRead(t);
      await readUp(t);
      final text = find
          .descendant(
            of: find.byType(MessageScreen),
            matching: find.textContaining('hay ', findRichText: true),
          )
          .evaluate()
          .isNotEmpty;
      expect(text, isTrue);
      final probe = t
          .widget<RichText>(
            find
                .descendant(
                  of: find.byType(MessageScreen),
                  matching: find.textContaining('hay ', findRichText: true),
                )
                .at(3),
          )
          .text
          .toPlainText();
      final y = t.getTopLeft(find.text(probe, findRichText: true)).dy;
      await arrives(t, 'theirs one');
      await t.pump(const Duration(milliseconds: 1500));
      chat.releaseMessages();
      await frames(t);
      await arrives(t, 'theirs two');
      expect(
        t.getTopLeft(find.text(probe, findRichText: true)).dy,
        closeTo(y, 2),
        reason: 'he was moved',
      );
    },
  );

  group('a message that arrives while the chat is being left', () {
    testWidgets(
      'control: after he has left and the read is answered, a new message stays unread',
      (WidgetTester t) async {
        server.readRows = server.rows.length - 1;
        await runApp(t);
        await openByTap(t);
        await leave(t);
        final told = server.told;
        await arrives(t, 'after he left');
        await frames(t);
        expect(server.told, told);
        expect(server.unread, 1);
        expect(number(t), 1);
      },
    );

    testWidgets('it stays unread and the sender is not told it was read', (
      WidgetTester t,
    ) async {
      server.readRows = server.rows.length - 1;
      await runApp(t);
      chat.holdMarkRead();
      await openByTap(t);
      await leave(t);
      final told = server.told;
      final read = server.readRows;
      await arrives(t, 'after he left');
      expect(server.told, told, reason: 'the app said read again');
      expect(server.readRows, read);
      chat.releaseMarkRead();
      await frames(t);
      expect(server.told, told, reason: 'the app said read after the answer');
      expect(server.unread, 1);
      expect(number(t), 1, reason: 'no unread number in the list');
    });

    testWidgets('control: a message that arrives while he looks is read', (
      WidgetTester t,
    ) async {
      server.readRows = server.rows.length - 1;
      await runApp(t);
      await openByTap(t);
      final told = server.told;
      await arrives(t, 'while he looks');
      await frames(t);
      expect(server.told, greaterThan(told));
    });
  });
}

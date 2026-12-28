// Somebody reads further up in an open chat and a message arrives. It stays
// unread everywhere (number, the server and so the sender's ticks, the phone's
// notification file) until he was at the bottom or opens the chat again.
import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/offline_app.dart' show hop, until;
import 'read_above_rig.dart';

const _away = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _back = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  late int told;

  /// The app runs, the chat is open at the newest message, all is read.
  Future<void> inChat(WidgetTester t) async {
    await runApp(t);
    expect(
      silenced(server.rows.last),
      isTrue,
      reason: 'fixture: the file says read',
    );
    await openByTap(t);
    expect(server.unread, 0, reason: 'fixture: all read');
    told = server.told;
  }

  void stillUnread(Message m, {int count = 1}) {
    expect(server.told, told, reason: 'no "read" went to the server');
    expect(server.unread, count, reason: 'the sender sees no "read"');
    expect(silenced(m), isFalse, reason: 'its notification is not silenced');
  }

  testWidgets(
    'he leaves with the back button: the message stays unread, and so does the next one',
    (t) async {
      await inChat(t);
      await readUp(t);
      final m = await arrives(t, 'one');
      stillUnread(m);
      await leave(t);
      stillUnread(m);
      expect(number(t), 1, reason: 'the number in the list');
      final next = await arrives(t, 'two');
      stillUnread(next, count: 2);
      expect(number(t), 2);
      await endApp(t);
    },
  );

  testWidgets('the app goes to the background and comes back: still unread', (
    t,
  ) async {
    await inChat(t);
    await readUp(t);
    final m = await arrives(t, 'one');
    await lifecycle(t, _away);
    stillUnread(m);
    await lifecycle(t, _back);
    await hop(t);
    stillUnread(m);
    await leave(t);
    stillUnread(m);
    expect(number(t), 1);
    await endApp(t);
  });

  testWidgets('the app is killed and started again: still unread', (t) async {
    await inChat(t);
    await readUp(t);
    final m = await arrives(t, 'one');
    stillUnread(m);
    await killAndStart(t, online: false);
    stillUnread(m);
    expect(number(t), 1, reason: 'the phone itself knows it, with no network');
    await killAndStart(t);
    stillUnread(m);
    expect(number(t), 1);
    await endApp(t);
  });

  testWidgets(
    'he stands at a search hit far up: the message stays unread when he leaves',
    (t) async {
      await inChat(t);
      // The search reads the phone's store; the backfill has filled it.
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
      final m = await arrives(t, 'one');
      stillUnread(m);
      await leave(t);
      stillUnread(m);
      expect(number(t), 1);
      await endApp(t);
    },
  );

  testWidgets('he goes down to the bottom: read once, no number', (t) async {
    await inChat(t);
    await readUp(t);
    final m = await arrives(t, 'one');
    stillUnread(m);
    await goDown(t);
    await until(
      t,
      'the message in the chat',
      () async => loaded(t).contains(m.id),
    );
    await goDown(t);
    expect(server.told, told + 1, reason: '"read" went out once');
    expect(server.unread, 0);
    await leave(t);
    expect(number(t), 0);
    expect(silenced(m), isTrue);
    await endApp(t);
  });

  testWidgets('he leaves and opens the chat again: read once, no number', (
    t,
  ) async {
    await inChat(t);
    await readUp(t);
    final m = await arrives(t, 'one');
    await leave(t);
    stillUnread(m);
    await openByTap(t);
    await hop(t);
    expect(server.told, told + 1, reason: '"read" went out once');
    expect(server.unread, 0);
    await leave(t);
    expect(number(t), 0);
    expect(silenced(m), isTrue);
    await endApp(t);
  });

  testWidgets('he is at the bottom: a message that arrives is read at once', (
    t,
  ) async {
    await inChat(t);
    final m = await arrives(t, 'one');
    expect(server.told, told + 1, reason: 'read at once, once');
    expect(server.unread, 0);
    await leave(t);
    expect(number(t), 0);
    expect(silenced(m), isTrue);
    await endApp(t);
  });
}

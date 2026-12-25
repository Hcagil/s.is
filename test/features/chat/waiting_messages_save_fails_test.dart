import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import '../../support/waiting_app.dart';

const bob = Member(userId: 'u2', displayName: 'Bob');

Future<WaitingApp> start(WidgetTester t) async {
  final dir = Directory.systemTemp.createTempSync('account');
  final app = WaitingApp(t, dir);
  app.chat.conversationsResult = const Ok([
    Conversation(id: 'c1', title: 'Hikers', other: bob),
  ]);
  await app.start();
  return app;
}

Future<void> switchToBob(WaitingApp app) async {
  app.session(const SignedOut());
  await app.hop();
  app.session(const Allowed(bob));
  await app.hop();
}

Future<void> end(WaitingApp app) async {
  await app.kill();
  await app.t.pump(const Duration(minutes: 3));
}

Future<void> wait(WaitingApp app, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await app.t.pump(const Duration(seconds: 1));
    if (i % 5 == 0) await app.hop();
  }
  await app.hop();
}

void main() {
  testWidgets(
    'every save fails with the network up: the texts still reach the server after about ten seconds, once, in order',
    (WidgetTester t) async {
      final app = await start(t);
      app.store.saveError = Exception('disk full');
      app.addText('one');
      await app.hop();
      app.addText('two');
      await app.hop();

      await wait(app, 5);
      expect(app.server.tries, isEmpty, reason: 'no tries before ten seconds');

      await wait(app, 25);
      expect(app.server.tries.map((x) => x.body).toList(), [
        'one',
        'two',
      ], reason: 'messages sent in order after delay');
      expect(
        app.server.accepted.length,
        2,
        reason: 'both messages accepted by server',
      );

      app.store.saveError = null;
      await wait(app, 120);
      expect(
        (app.store.saved['u1'] ?? []).map((r) => r.body).toList(),
        isEmpty,
        reason: 'sent message not stored as waiting',
      );

      await app.kill();
      await app.start();
      await wait(app, 90);
      expect(
        app.server.tries.length,
        2,
        reason: 'no duplicate sends after restart',
      );

      await end(app);
    },
  );

  testWidgets(
    'saves that fail for only five seconds: nothing is sent meanwhile, and the text goes once when saving works',
    (WidgetTester t) async {
      final app = await start(t);
      app.store.saveError = Exception('disk full');
      app.addText('short trouble');
      await wait(app, 4);
      expect(
        app.store.failedSaves,
        greaterThan(0),
        reason: 'failed save counted',
      );
      expect(app.server.tries, isEmpty, reason: 'no send while saving fails');

      app.store.saveError = null;
      await wait(app, 60);
      expect(app.server.tries.map((x) => x.body).toList(), [
        'short trouble',
      ], reason: 'message sent once after error cleared');

      await app.kill();
      await app.start();
      await wait(app, 90);
      expect(
        app.server.tries.length,
        1,
        reason: 'no duplicate send after restart',
      );

      await end(app);
    },
  );

  testWidgets('a second trouble with saving starts its own ten seconds', (
    WidgetTester t,
  ) async {
    final app = await start(t);
    app.store.saveError = Exception('disk full');
    app.addText('first');
    await wait(app, 5);
    app.store.saveError = null;
    await wait(app, 15);
    expect(app.server.tries.map((x) => x.body).toList(), [
      'first',
    ], reason: 'first text sent after saving works');
    app.store.saveError = Exception('disk full');
    app.addText('second');
    await wait(app, 4);
    expect(app.server.tries.map((x) => x.body).toList(), [
      'first',
    ], reason: 'nothing goes in the first seconds of the new trouble');
    app.store.saveError = null;
    await wait(app, 70);
    expect(app.server.tries.map((x) => x.body).toList(), [
      'first',
      'second',
    ], reason: 'second text sent once');
    await end(app);
  });

  testWidgets(
    'the account changes during the ten seconds of failing saves: nothing of the first person is sent, written or shown',
    (WidgetTester t) async {
      final app = await start(t);
      app.store.saveError = Exception('disk full');
      app.addText('secret of A');
      await wait(app, 5);
      expect(
        app.server.tries,
        isEmpty,
        reason: 'setup: no send while saving fails',
      );

      app.server.answer = (x) async =>
          const NetworkFailure('offline', retryable: true);
      await switchToBob(app);
      app.addText('from B');
      await wait(app, 3);
      expect(app.waiting().map((m) => m.body).toList(), [
        'from B',
      ], reason: "only B's text is shown to B");
      app.store.saveError = null;
      await wait(app, 70);
      expect((app.store.saved['u2'] ?? []).map((r) => r.body).toList(), [
        'from B',
      ], reason: "only B's text is saved under B");
      app.store.saveError = Exception('disk full');
      app.server.tries.clear();
      app.server.answer = null;
      await wait(app, 90);

      expect(app.server.tries.map((x) => x.body).toList(), [
        'from B',
      ], reason: 'only the message of Bob is sent');

      app.store.saveError = null;
      await wait(app, 120);
      expect(app.server.tries.map((x) => x.body).toList(), [
        'from B',
      ], reason: 'no duplicate send after error cleared');

      expect(
        app.waiting().map((m) => m.body),
        isNot(contains('secret of A')),
        reason: 'A\'s text not in waiting list',
      );
      expect(
        app.drafts.draftFor('c1').text,
        isNot(contains('secret of A')),
        reason: 'draft for B does not contain A\'s text',
      );
      expect(
        (app.store.saved['u2'] ?? []).map((r) => r.body),
        isNot(contains('secret of A')),
        reason: 'store for B does not contain A\'s text',
      );

      await end(app);
    },
  );
}

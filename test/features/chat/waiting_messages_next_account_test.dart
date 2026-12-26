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

void main() {
  testWidgets(
    'the next person sends in the same chat: the waiting text of the person who signed out is not sent, shown or saved as theirs',
    (WidgetTester t) async {
      final app = await start(t);
      app.server.answer = (x) async =>
          const NetworkFailure('offline', retryable: true);
      app.addText('secret of A');
      await app.hop();
      expect(app.server.tries, isNotEmpty, reason: 'setup: message queued');
      expect(app.waiting().map((m) => m.body), [
        'secret of A',
      ], reason: 'setup: waiting message');

      await switchToBob(app);

      final before = app.server.tries.length;

      app.addText('from B');
      await app.hop();
      expect(app.waiting().map((m) => m.body).toList(), [
        'from B',
      ], reason: "only B's text is shown to B");
      expect((app.store.saved['u2'] ?? []).map((r) => r.body).toList(), [
        'from B',
      ], reason: "only B's text is saved under B");
      app.server.answer = null; // network is back
      await t.pump(const Duration(seconds: 90));
      await app.hop();

      expect(app.server.tries.skip(before).map((x) => x.body).toSet(), {
        'from B',
      }, reason: "A's text is never sent as B");
      expect(app.server.accepted.length, 1, reason: "B's text is stored once");
      expect(
        app.waiting().map((m) => m.body),
        isNot(contains('secret of A')),
        reason: "waiting messages still contain A's text",
      );
      expect(
        app.drafts.draftFor('c1').text,
        isNot(contains('secret of A')),
        reason: "draft for B contains A's text",
      );
      expect(
        (app.store.saved['u2'] ?? []).map((r) => r.body),
        isNot(contains('secret of A')),
        reason: "store for B contains A's text",
      );

      await end(app);
    },
  );
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import '../../support/waiting_app.dart';
import '../../support/waiting_server.dart';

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

Future<void> expectNothingOfA(WaitingApp app, int before) async {
  await app.t.pump(const Duration(seconds: 30));
  await app.hop();
  expect(
    app.server.tries.length,
    before,
    reason: 'a message of the signed-out person was sent',
  );
  expect(
    app.drafts.draftFor('c1').text,
    isEmpty,
    reason: "A's text is in B's write box",
  );
  expect(
    app.drafts.consumeFailure('c1'),
    isNull,
    reason: "B was told about A's message",
  );
}

Future<void> end(WaitingApp app) async {
  await app.kill();
  await app.t.pump(const Duration(minutes: 3));
}

void add(WaitingApp app, String kind) {
  switch (kind) {
    case 'text':
      app.addText('secret of A');
      break;
    case 'photo':
      app.addPhoto(body: 'caption of A');
      break;
    case 'file':
      app.addFile('f1');
      break;
    case 'voice message':
      app.addVoice('a1');
      break;
  }
}

void main() {
  testWidgets(
    'signed out while the text is being saved on the phone: not sent',
    (WidgetTester t) async {
      final app = await start(t);
      app.store.saveDelay = const Duration(seconds: 2);
      add(app, 'text');
      await t.pump(const Duration(milliseconds: 100));
      expect(app.server.tries, isEmpty, reason: 'setup: not sent yet');
      await switchToBob(app);
      await t.pump(const Duration(seconds: 3));
      await app.hop();
      await expectNothingOfA(app, 0);
      await end(app);
    },
  );

  testWidgets('signed out while the video is being shrunk: not sent', (
    WidgetTester t,
  ) async {
    final app = await start(t);
    final gate = Completer<void>();
    app.videos.gate = gate;
    app.addVideo('v1');
    await app.hop();
    expect(app.videos.shrinks, 1, reason: 'setup: the shrink is waiting');
    await switchToBob(app);
    gate.complete();
    await app.hop();
    await expectNothingOfA(app, 0);
    await end(app);
  });

  testWidgets(
    'signed out while a photo is being copied: nothing is queued and the copy is deleted',
    (WidgetTester t) async {
      final app = WaitingApp(t, Directory.systemTemp.createTempSync('account'));
      app.diskLatency = const Duration(seconds: 2);
      await app.start();
      app.addPhoto(body: 'caption of A');
      await t.pump(const Duration(milliseconds: 100));
      expect(
        app.server.tries,
        isEmpty,
        reason: 'setup: the copy is still being made',
      );
      await switchToBob(app);
      await t.pump(const Duration(seconds: 5));
      await app.hop();
      expect(app.waiting(), isEmpty, reason: "A's photo was queued for B");
      expect(
        app.keptPhotos(),
        isEmpty,
        reason: "A's photo copy stayed on the phone",
      );
      await expectNothingOfA(app, 0);
      await end(app);
    },
  );
  testWidgets('signed out while the sign-in is being renewed: no further try', (
    WidgetTester t,
  ) async {
    final renewal = Completer<void>();
    var renewals = 0;
    final expired = (await t.runAsync(
      () =>
          failureFor(401, body: '{"code":"PGRST303","message":"JWT expired"}'),
    ))!;
    final app = WaitingApp(t, Directory.systemTemp.createTempSync('account'));
    app.renew = () {
      renewals++;
      return renewal.future;
    };
    await app.start();
    app.server.answer = (x) async => expired;
    app.addText('secret of A');
    await app.hop();
    expect(renewals, 1, reason: 'setup: the renewal is waiting');
    expect(app.server.tries, hasLength(1));
    await switchToBob(app);
    renewal.complete();
    await app.hop();
    await expectNothingOfA(app, 1);
    await end(app);
  });
  for (final kind in ['text', 'photo', 'file', 'voice message']) {
    for (final pair in [
      ('refused for good', const DeniedFailure()),
      ('busy', const NetworkFailure('busy', retryable: true)),
    ]) {
      testWidgets(
        'a ${pair.$1} answer for a $kind arriving after the switch changes nothing for B',
        (WidgetTester t) async {
          final app = await start(t);
          final gate = Completer<void>();
          app.server.answer = (x) async {
            await gate.future;
            return pair.$2;
          };
          add(app, kind);
          await app.hop();
          expect(
            app.server.tries,
            hasLength(1),
            reason: 'setup: the send is in flight',
          );
          await switchToBob(app);
          gate.complete();
          await app.hop();
          await expectNothingOfA(app, 1);
          await end(app);
        },
      );
    }
  }
}

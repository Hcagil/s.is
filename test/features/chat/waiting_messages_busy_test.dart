// Waiting messages when the server is busy (2026-12-24): a chat holds a text,
// a photo, a video, a file and a voice message; a busy server or an expired
// sign-in must lose none of them, and one message refused for good leaves
// alone. Written from the contract, never from how the queue is built.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../support/waiting_app.dart';
import '../../support/waiting_server.dart';

const expiredDb =
    '{"code":"PGRST303","details":null,"hint":null,"message":"JWT expired"}';
const expiredFiles =
    r'{"statusCode":"403","error":"Unauthorized","message":"\"exp\" claim timestamp check failed","code":"AccessDenied"}';
const blockedByMe =
    '{"code":"BLCK1","details":null,"hint":null,"message":"blocked"}';
const kinds = ['text', 'photo', 'video', 'file', 'voice message'];

void main() {
  late Directory dir;
  late Map<bool, List<Failure>> busy;
  late Failure blocked;

  setUpAll(() async {
    busy = {
      for (final media in [false, true])
        media: [
          await failureFor(503, storage: media),
          await failureFor(429, storage: media),
          await failureFor(
            media ? 400 : 401,
            body: media ? expiredFiles : expiredDb,
            storage: media,
          ),
        ],
    };
    blocked = await failureFor(400, body: blockedByMe);
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('waiting');
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  /// Runs the clock in half seconds until [done] or [max] has passed, calling [check] after each step.
  Future<void> runUntil(
    WaitingApp app,
    bool Function() done, {
    Duration max = const Duration(minutes: 10),
    void Function()? check,
  }) async {
    for (
      var past = Duration.zero;
      past < max && !done();
      past += const Duration(milliseconds: 500)
    ) {
      await app.t.pump(const Duration(milliseconds: 500));
      await app.hop();
      check?.call();
    }
  }

  testWidgets(
    '503, then 429, then sign-in expired, then OK, for each of the five: none is lost, each goes out once, in order',
    (t) async {
      final app = WaitingApp(t, dir);
      await app.start();
      app.server.answer = (x) async {
        final n = app.server.triesOf(x.id);
        return n <= 3 ? busy[x.media]![n - 1] : null;
      };
      final all = await app.addFive();
      app.expectNothingLost(all, 'after the first answer');
      await runUntil(
        app,
        () => app.server.accepted.length >= 5,
        check: () =>
            app.expectNothingLost(all, 'after try ${app.server.tries.length}'),
      );
      await app.hop();
      expect(
        app.server.accepted,
        all,
        reason: 'each message once, in the order it was written',
      );
      expect(app.ids(), isEmpty);
      expect(
        app.drafts.draftFor('c1').text,
        isEmpty,
        reason: 'nothing falls back into the write box',
      );
      await t.pump(const Duration(seconds: 30)); // leftover timers
    },
  );

  for (var k = 0; k < 5; k++) {
    testWidgets('one 503 while the ${kinds[k]} is on its way loses nothing', (
      t,
    ) async {
      final app = WaitingApp(t, dir);
      await app.start();
      late List<String> all = const [];
      app.server.answer = (x) async =>
          app.server.tries.where((y) => y.id == x.id).length == 1 &&
              app.server.accepted.length == k
          ? busy[x.media]!.first
          : null;
      all = await app.addFive();
      app.expectNothingLost(all, 'after the 503');
      await runUntil(
        app,
        () => app.server.accepted.length >= 5,
        max: const Duration(minutes: 2),
        check: () => app.expectNothingLost(all, 'after the 503'),
      );
      await app.hop();
      expect(app.server.accepted, all);
      expect(
        app.server.triesOf(all[k]),
        2,
        reason: 'refused once, then tried again',
      );
      await t.pump(const Duration(seconds: 30)); // leftover timers
    });
  }

  for (final (name, why) in [
    ('I blocked this person', () => blocked),
    ('not in the group any more', () => const DeniedFailure() as Failure),
  ]) {
    testWidgets(
      'refused for good ($name): only that message leaves, its text goes back to the write box, the others go out',
      (t) async {
        final app = WaitingApp(t, dir);
        await app.start();
        app.server.answer = (x) async =>
            x.body == 'refused text' ? why() : null;
        final all = await app.addAll([
          () => app.addText('first'),
          () => app.addText('refused text'),
          () => app.addPhoto(body: 'caption'),
          () => app.addFile('f1'),
          () => app.addText('last'),
        ]);
        final others = [...all]..removeAt(1);
        await runUntil(
          app,
          () => app.server.accepted.length >= 4,
          max: const Duration(minutes: 2),
        );
        await app.hop();
        expect(
          app.server.accepted,
          others,
          reason: 'the messages beside the refused one were lost',
        );
        expect(app.ids(), isEmpty, reason: 'the refused one leaves the list');
        expect(
          app.drafts.draftFor('c1').text,
          'refused text',
          reason: 'only its own text comes back, and it is not lost',
        );
        expect(
          app.drafts.consumeFailure('c1'),
          isNotNull,
          reason: 'the person is told',
        );
        expect(
          app.server.triesOf(all[1]),
          1,
          reason: 'a refusal is not tried again',
        );
        await t.pump(const Duration(seconds: 30)); // leftover timers
      },
    );
  }

  testWidgets(
    'a photo refused for good: its caption is not lost and the others go out',
    (t) async {
      final app = WaitingApp(t, dir);
      await app.start();
      app.server.answer = (x) async =>
          x.body == 'caption' ? const DeniedFailure() : null;
      final all = await app.addAll([
        () => app.addText('first'),
        () => app.addPhoto(body: 'caption'),
        () => app.addVideo('v1'),
        () => app.addText('last'),
      ]);
      final others = [...all]..removeAt(1);
      await runUntil(
        app,
        () => app.server.accepted.length >= 3,
        max: const Duration(minutes: 2),
      );
      await app.hop();
      expect(
        app.server.accepted,
        others,
        reason: 'the messages beside the refused one were lost',
      );
      expect(app.ids(), isEmpty);
      expect(
        app.drafts.draftFor('c1').text,
        'caption',
        reason: 'the words under the photo are not lost',
      );
      await t.pump(const Duration(seconds: 30)); // leftover timers
    },
  );
}

// When a waiting message is tried again, and when it steps aside (2026-12-24):
// a request that never answers ends, pauses grow up to a limit, the background
// and a restart lose nothing, and one message the server can never store does
// not block its chat for ever. The limits below are the most the contract
// allows; the real values are the app's own choice.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../support/waiting_app.dart';
import '../../support/waiting_server.dart';

const longestTry = Duration(minutes: 10);
const longestPause = Duration(minutes: 5);
const longestBlock = Duration(hours: 3);

void main() {
  late Directory dir;
  late Failure busy;
  late Failure busyFiles;

  setUpAll(() async {
    busy = await failureFor(503);
    busyFiles = await failureFor(503, storage: true);
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('waiting');
  });

  tearDown(() {
    dir.deleteSync(recursive: true);
  });

  Failure busyFor(WaitingTry x) => x.media ? busyFiles : busy;

  /// Moves the clock by [step] until [done] or [max] has passed.
  Future<void> runUntil(
    WaitingApp app,
    bool Function() done,
    Duration max, {
    Duration step = const Duration(seconds: 1),
  }) async {
    for (var past = Duration.zero; past < max && !done(); past += step) {
      await app.t.pump(step);
      await app.hop();
    }
  }

  void add(WaitingApp app, String kind) {
    switch (kind) {
      case 'text':
        app.addText('stuck');
        break;
      case 'photo':
        app.addPhoto();
        break;
      case 'file':
        app.addFile('f1');
        break;
    }
  }

  for (final kind in ['text', 'photo', 'file']) {
    testWidgets(
      'a $kind whose request never answers ends after a time limit and is tried again',
      (WidgetTester t) async {
        final app = WaitingApp(t, dir);
        await app.start();
        app.server.answer = (x) async => app.server.tries.length == 1
            ? await Completer<Failure?>().future
            : null;
        final all = await app.addAll([
          () => add(app, kind),
          () => app.addText('next'),
        ]);
        expect(app.server.tries, hasLength(1));
        await runUntil(
          app,
          () => app.server.accepted.length >= 2,
          longestTry,
          step: const Duration(seconds: 5),
        );
        expect(
          app.server.triesOf(all.first),
          2,
          reason: 'the request that never answered was never tried again',
        );
        expect(app.server.accepted, all);
        expect(app.ids(), isEmpty);
        await t.pump(const Duration(seconds: 30));
      },
    );
  }

  testWidgets('while one chat hangs, another chat sends', (
    WidgetTester t,
  ) async {
    final app = WaitingApp(t, dir);
    await app.start();
    app.server.answer = (x) async =>
        x.conversationId == 'c1' ? await Completer<Failure?>().future : null;
    app.addText('stuck');
    app.addText('free', chat: 'c2');
    final free = app.ids('c2').single;
    await app.hop();
    expect(app.server.accepted, [free]);
    expect(app.ids('c2'), isEmpty);
    expect(app.ids(), hasLength(1), reason: 'the hanging one still waits');
    await app.kill();
    await t.pump(longestTry);
  });

  testWidgets('pauses between tries grow and have an upper limit', (
    WidgetTester t,
  ) async {
    final app = WaitingApp(t, dir);
    await app.start();
    final at = <DateTime>[];
    app.server.answer = (x) async {
      at.add(t.binding.clock.now());
      return busy;
    };
    app.addText('hello');
    await app.hop();
    await runUntil(
      app,
      () => at.length >= 8 || app.ids().isEmpty,
      const Duration(minutes: 40),
    );
    expect(
      at.length,
      greaterThanOrEqualTo(8),
      reason: 'the message was given up after ${at.length} tries',
    );
    final gaps = [for (var i = 1; i < 8; i++) at[i].difference(at[i - 1])];
    expect(
      gaps.every((g) => g >= const Duration(milliseconds: 500)),
      isTrue,
      reason: 'no hammering: $gaps',
    );
    expect(gaps.last, greaterThan(gaps.first), reason: 'pauses grow: $gaps');
    expect(
      gaps.every((g) => g <= longestPause),
      isTrue,
      reason: 'pauses have a limit: $gaps',
    );
    expect(app.ids(), hasLength(1));
    await app.kill();
    await t.pump(longestTry);
  });

  testWidgets(
    'a busy server, then the background, then back: nothing is lost and it goes at once',
    (WidgetTester t) async {
      final app = WaitingApp(t, dir);
      await app.start();
      app.server.answer = (x) async =>
          app.server.tries.length == 1 ? busyFor(x) : null;
      final all = await app.addFive();
      app.expectNothingLost(all, 'after the 503');
      app.queue.pauseForBackground();
      final before = app.server.tries.length;
      await t.pump(const Duration(minutes: 5));
      await app.hop();
      expect(
        app.server.tries,
        hasLength(before),
        reason: 'no try while hidden',
      );
      app.expectNothingLost(all, 'in the background');
      app.queue.resumeForeground();
      await runUntil(
        app,
        () => app.server.accepted.length >= 5,
        const Duration(minutes: 1),
      );
      expect(app.server.accepted, all);
      await t.pump(const Duration(seconds: 30));
    },
  );

  testWidgets(
    'a busy server, then the app is killed: the next start sends all five once, in order',
    (WidgetTester t) async {
      final app = WaitingApp(t, dir);
      await app.start();
      var down = true;
      app.server.answer = (x) async => down ? busyFor(x) : null;
      final all = await app.addFive();
      app.expectNothingLost(all, 'after the 503');
      await app.kill();
      down = false;
      await app.start();
      await runUntil(
        app,
        () => app.server.accepted.length >= 5,
        const Duration(minutes: 1),
      );
      expect(
        app.server.accepted,
        all,
        reason: 'each once, in order, after the restart',
      );
      expect(app.ids(), isEmpty);
      await t.pump(const Duration(seconds: 30));
    },
  );

  for (final kind in ['text', 'photo']) {
    testWidgets(
      'a $kind the server fails for ever steps aside: the chat goes on, it stays waiting, and goes out when the server can',
      (WidgetTester t) async {
        final app = WaitingApp(t, dir);
        await app.start();
        var broken = true;
        app.server.answer = (x) async =>
            broken && x.id == app.server.tries.first.id ? busyFor(x) : null;
        final all = await app.addAll([
          () => add(app, kind),
          () => app.addText('second'),
          () => app.addFile('f2'),
        ]);
        final stuck = all.first;
        final others = all.sublist(1);
        await runUntil(
          app,
          () => app.server.accepted.length >= 2 || !app.ids().contains(stuck),
          longestBlock,
          step: const Duration(seconds: 30),
        );
        expect(
          app.ids(),
          contains(stuck),
          reason: 'the failing message must stay visible as waiting',
        );
        expect(
          app.server.accepted,
          others,
          reason: 'one failing message blocks its chat for ever',
        );
        expect(
          app.waiting().single.sending,
          isTrue,
          reason: 'it shows as waiting',
        );
        if (kind == 'photo') {
          expect(
            app.keptPhotos(),
            isNotEmpty,
            reason: 'its kept photo was deleted before it was sent',
          );
        }
        broken = false;
        app.queue.pauseForBackground();
        app.queue.resumeForeground();
        await runUntil(
          app,
          () => app.server.accepted.length >= 3,
          longestPause,
        );
        expect(app.server.accepted, [
          ...others,
          stuck,
        ], reason: 'it goes out once the server can');
        expect(app.ids(), isEmpty);
        await t.pump(const Duration(seconds: 30));
      },
    );
  }
}

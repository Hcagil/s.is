import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/send_limits.dart';

import '../../support/waiting_app.dart';
import '../../support/waiting_server.dart';

const expiredDb =
    '{"code":"PGRST303","details":null,"hint":null,"message":"JWT expired"}';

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

Future<void> end(WaitingApp app) async {
  await app.kill();
  await app.t.pump(const Duration(minutes: 3));
}

void main() {
  late Directory dir;
  late Failure busy, tooMany, expired;

  setUpAll(() async {
    busy = await failureFor(503);
    tooMany = await failureFor(429);
    expired = await failureFor(401, body: expiredDb);
  });

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('limits');
  });

  tearDown(() async {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  testWidgets('two chats meet an expired sign‑in: it is renewed once, '
      'both messages go out, and a later expiry is renewed again', (
    WidgetTester t,
  ) async {
    final app = WaitingApp(t, dir);
    var renewals = 0;
    app.renew = () async {
      renewals++;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    };
    await app.start();

    final gate = Completer<void>();
    app.server.answer = (x) async {
      if (app.server.triesOf(x.id) > 1) return null;
      await gate.future;
      return expired;
    };

    app.addText('one');
    app.addText('two', chat: 'c2');
    await app.hop();
    expect(
      app.server.tries,
      hasLength(2),
      reason: 'setup: both sends are in flight',
    );
    gate.complete();
    await runUntil(
      app,
      () => app.server.accepted.length >= 2,
      const Duration(minutes: 2),
    );
    expect(app.server.accepted, hasLength(2));
    expect(renewals, 1, reason: 'one renewal for both chats');

    app.addText('three');
    await runUntil(
      app,
      () => app.server.accepted.length >= 3,
      const Duration(minutes: 2),
    );
    expect(app.server.accepted, hasLength(3));
    expect(renewals, 2, reason: 'a later expiry is renewed again');
    await end(app);
  });

  testWidgets('a renewal that fails keeps the message, which goes out later', (
    WidgetTester t,
  ) async {
    final app = WaitingApp(t, dir);
    app.renew = () async => throw Exception('renewal failed');
    await app.start();

    app.server.answer = (x) async =>
        app.server.triesOf(x.id) <= 3 ? expired : null;

    app.addText('hello');
    await app.hop();
    expect(app.ids(), hasLength(1));
    final id = app.ids().single;
    await runUntil(
      app,
      () => app.server.accepted.isNotEmpty,
      const Duration(minutes: 10),
    );
    expect(app.server.accepted, [id]);
    expect(app.drafts.draftFor('c1').text, isEmpty);
    await end(app);
  });

  testWidgets(
    'the 15th failure of the same message, not the 14th, lets the next one pass',
    (WidgetTester t) async {
      final app = WaitingApp(t, dir);
      await app.start();

      int? stuckTriesWhenNextWent;
      String? stuck;
      app.server.answer = (x) async {
        stuck ??= x.id;
        if (x.id == stuck) return busy;
        stuckTriesWhenNextWent ??= app.server.triesOf(stuck!);
        return null;
      };

      app.addText('stuck');
      app.addText('second');
      await app.hop();
      await runUntil(
        app,
        () => stuckTriesWhenNextWent != null,
        const Duration(hours: 1),
        step: const Duration(seconds: 10),
      );
      expect(stuckTriesWhenNextWent, 15);
      expect(app.ids(), contains(stuck));
      await end(app);
    },
  );

  testWidgets('too many requests (429) never makes a message step aside', (
    WidgetTester t,
  ) async {
    final app = WaitingApp(t, dir);
    await app.start();

    String? first;
    app.server.answer = (x) async {
      first ??= x.id;
      return x.id == first ? tooMany : null;
    };

    app.addText('stuck');
    app.addText('second');
    await runUntil(
      app,
      () => first != null && app.server.triesOf(first!) >= 20,
      const Duration(hours: 1),
      step: const Duration(seconds: 10),
    );
    expect(app.server.triesOf(first!), greaterThanOrEqualTo(20));
    expect(app.server.accepted, isEmpty);
    expect(app.ids(), hasLength(2));
    await end(app);
  });

  testWidgets('a message written during a busy pause waits for the pause', (
    WidgetTester t,
  ) async {
    final app = WaitingApp(t, dir);
    await app.start();

    app.server.answer = (x) async => busy;
    app.addText('first');
    await app.hop();
    await runUntil(
      app,
      () => app.server.tries.length >= 5,
      const Duration(minutes: 10),
      step: const Duration(milliseconds: 500),
    );
    final before = app.server.tries.length;
    app.addText('second');
    await app.hop();
    await t.pump(const Duration(seconds: 2));
    await app.hop();
    expect(
      app.server.tries.length,
      before,
      reason: 'the new message cut the pause short',
    );
    expect(app.ids(), hasLength(2));
    await end(app);
  });

  testWidgets(
    'a server that refuses freshly renewed tokens: no new renewal before the longest pause, for all chats together',
    (WidgetTester t) async {
      final app = WaitingApp(t, dir);
      final at = <DateTime>[];
      app.renew = () async => at.add(t.binding.clock.now());
      await app.start();

      app.server.answer = (x) async => expired;
      app.addText('a');
      app.addText('b', chat: 'c2');
      app.addText('c', chat: 'c3');
      await app.hop();
      await runUntil(app, () => false, const Duration(minutes: 6));
      expect(at, isNotEmpty);
      final gaps = [
        for (var i = 1; i < at.length; i++) at[i].difference(at[i - 1]),
      ];
      expect(
        gaps.every(
          (g) => g >= SendLimits.longestPause - const Duration(seconds: 2),
        ),
        isTrue,
        reason: '${at.length} renewals in 6 minutes: $gaps',
      );
      expect(app.ids(), hasLength(1));
      expect(app.ids('c2'), hasLength(1));
      expect(app.ids('c3'), hasLength(1));
      await end(app);
    },
  );

  for (final pair in [
    ('emptied by hand', (WaitingApp a) => a.drafts.setText('c1', '')),
    ('cleared after sending', (WaitingApp a) => a.drafts.clear('c1')),
  ]) {
    testWidgets('a refused text is gone once the box is ${pair.$1}', (
      WidgetTester t,
    ) async {
      final app = WaitingApp(t, dir);
      await app.start();

      app.server.answer = (x) async =>
          x.body.startsWith('refused') ? const DeniedFailure() : null;
      app.addText('refused one');
      await runUntil(
        app,
        () => app.drafts.draftFor('c1').text.isNotEmpty,
        const Duration(minutes: 1),
      );
      expect(app.drafts.draftFor('c1').text, 'refused one');
      pair.$2(app);
      app.addText('refused two');
      await runUntil(
        app,
        () => app.drafts.draftFor('c1').text.isNotEmpty,
        const Duration(minutes: 1),
      );
      expect(
        app.drafts.draftFor('c1').text,
        'refused two',
        reason: 'the old refused text came back',
      );
      await end(app);
    });
  }
}

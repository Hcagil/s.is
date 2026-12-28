// Tests for quick successive taps on the presence switch with a slow network.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';

import 'lost_switch_test.dart' show flush;
import 'share_wish_support.dart';

Future<void> answers(
  WidgetTester t,
  Slow server,
  Completer<void> first,
  Completer<void> second, {
  required bool slowRead,
}) async {
  server.saveHold = null;
  final read = slowRead ? Completer<void>() : null;
  server.loadGate = read;
  first.complete();
  await flush(t);
  second.complete();
  await flush(t);
  server.loadGate = null;
  read?.complete();
  await flush(t);
  await t.pump(const Duration(seconds: 2));
  await flush(t);
}

void main() {
  for (final slowRead in [false, true]) {
    testWidgets(
      'off, then on before the first answer: on as soon as both answers are there ($slowRead)',
      (WidgetTester t) async {
        final server = Slow();
        final p = await open(t, server, Store());
        expect(p.shown, isTrue, reason: 'fixture');
        expect(p.visible, isTrue, reason: 'fixture');

        final g1 = server.saveHold = Completer<void>();
        var answered = 0;
        unawaited(p.share(false).then((_) => answered++));
        await flush(t);

        final g2 = server.saveHold = Completer<void>();
        unawaited(p.share(true).then((_) => answered++));
        await flush(t);

        expect(answered, 0, reason: 'fixture: no answer before the second tap');

        await answers(t, server, g1, g2, slowRead: slowRead);

        expect(
          server.profile.sharePresence,
          isTrue,
          reason: 'fixture: the server has on',
        );
        expect(p.shown, isTrue, reason: 'the switch stands on');
        expect(p.visible, isTrue, reason: 'the phone acts so');

        await close(t, p);
      },
    );

    testWidgets(
      'two switches turned on quickly: both on as soon as both answers are there ($slowRead)',
      (WidgetTester t) async {
        final server = Slow()
          ..profile = const OwnProfile(
            userId: 'u1',
            displayName: 'Maya',
            tag: 'maya',
            onboardingDone: true,
            sharePresence: false,
            shareTyping: false,
          );
        final p = await open(t, server, Store());
        bool? typing() => p.c.read(ownProfileProvider).value?.shareTyping;

        expect(p.shown, isFalse, reason: 'fixture: switch off');
        expect(typing(), isFalse, reason: 'fixture: typing off');
        expect(p.visible, isFalse, reason: 'fixture: not visible');

        final g1 = server.saveHold = Completer<void>();
        var answered = 0;
        unawaited(p.share(true).then((_) => answered++));
        await flush(t);

        final g2 = server.saveHold = Completer<void>();
        unawaited(
          p.c
              .read(ownProfileProvider.notifier)
              .setSharing(typing: true)
              .then((_) => answered++),
        );
        await flush(t);

        expect(answered, 0, reason: 'fixture: no answer before the second tap');

        await answers(t, server, g1, g2, slowRead: slowRead);

        expect(
          server.profile.sharePresence,
          isTrue,
          reason: 'server has presence on',
        );
        expect(
          server.profile.shareTyping,
          isTrue,
          reason: 'server has typing on',
        );
        expect(p.shown, isTrue, reason: 'switch stands on');
        expect(typing(), isTrue, reason: 'typing flag on');
        expect(p.visible, isTrue, reason: 'phone acts so');

        await close(t, p);
      },
    );
  }
}

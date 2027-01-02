// A kept "off" that cannot be read: until a read has run, nothing is sent to
// the server and no switch changes. SIS never turns off what the person did
// not turn off.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import '../../support/sis_ui.dart' show switchedOn;
import '../profile/switch_told_test.dart' show openPrivacy;
import 'lost_off_test.dart' show FailsOnce, Unreadable, endSis, pumpSis;
import 'lost_switch_test.dart' show Server;
import 'share_wish_support.dart';

/// What the server holds: online, typing, last seen.
(bool, bool, bool) held(Server s) =>
    (s.profile.sharePresence, s.profile.shareTyping, s.profile.shareLastSeen);

void main() {
  for (final downFirst in [false, true]) {
    final when = downFirst ? ', the server is away at first' : '';
    testWidgets('never readable$when: nothing is sent, nothing is turned off', (
      WidgetTester t,
    ) async {
      final server = Server()..down = downFirst;
      final store = Unreadable()
        ..kept['u1'] = {ShareKind.presence}
        ..broken = true;
      final p = await open(t, server, store);
      await watch(t, const Duration(minutes: 1), () {});
      server.down = false;
      await watch(t, const Duration(minutes: 20), () {
        expect(held(server), (
          true,
          true,
          true,
        ), reason: 'turned off, and nobody asked for it');
      });
      expect(
        server.saves,
        isEmpty,
        reason: 'sent without knowing what was kept',
      );
      expect(store.kept['u1'], {ShareKind.presence}, reason: 'erased');
      await close(t, p);
    });
  }

  testWidgets('never readable: no switch on the privacy page changes', (
    WidgetTester t,
  ) async {
    final server = Server();
    final store = Unreadable()
      ..kept['u1'] = {ShareKind.presence}
      ..broken = true;
    await pumpSis(t, server, store);
    await openPrivacy(t);
    for (var i = 0; i < 120; i++) {
      await t.pump(const Duration(seconds: 5));
      for (final k in ['share-presence', 'share-typing', 'share-last-seen']) {
        expect(
          switchedOn(t, find.byKey(ValueKey(k))),
          isTrue,
          reason: '$k went off by itself',
        );
      }
    }
    expect(server.saves, isEmpty);
    await endSis(t);
  });

  testWidgets('readable after ten minutes: exactly the kept ones are sent', (
    WidgetTester t,
  ) async {
    final server = Server();
    final store = Unreadable()
      ..kept['u1'] = {ShareKind.presence, ShareKind.lastSeen}
      ..broken = true;
    final p = await open(t, server, store);
    await watch(t, const Duration(minutes: 10), () {});
    expect(held(server), (true, true, true), reason: 'before any read ran');
    store.broken = false;
    await watch(t, const Duration(minutes: 10), () {});
    expect(held(server), (false, true, false));
    await close(t, p);
  });

  testWidgets(
    'the first read fails, the second works: exactly the kept ones are sent',
    (WidgetTester t) async {
      final server = Server();
      final store = FailsOnce()
        ..kept['u1'] = {ShareKind.presence, ShareKind.lastSeen};
      final p = await open(t, server, store);
      await watch(t, const Duration(minutes: 10), () {});
      expect(store.failed, 1, reason: 'fixture');
      expect(held(server), (false, true, false));
      await close(t, p);
    },
  );
}

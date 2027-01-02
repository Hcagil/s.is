// Without internet a sharing switch is turned off, then on (refused, shown
// off). When the internet returns, the switch and the server must stay off.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../support/cold_offline_app.dart';
import '../../support/sis_ui.dart' show switchedOn;
import '../profile/switch_told_test.dart' show openPrivacy;
import 'lost_off_tap_test.dart' show tapSwitch;
import 'lost_off_test.dart' show endSis, pumpSis;
import 'lost_switch_test.dart' show Server, offline;
import 'share_wish_support.dart' show Store;

typedef Read = bool Function(Server s);

final List<(String, String, Read)> names = [
  ('share-last-seen', 'last seen', (Server s) => s.profile.shareLastSeen),
  ('share-typing', 'typing', (Server s) => s.profile.shareTyping),
  ('share-presence', 'online', (Server s) => s.profile.sharePresence),
];

bool on(WidgetTester t, String key) => switchedOn(t, find.byKey(ValueKey(key)));

void cut(Server s) {
  s.refuse = const Err(offline);
  s.down = true;
}

void back(Server s) {
  s.refuse = null;
  s.down = false;
}

Future<void> noticeGone(WidgetTester t) =>
    t.pumpAndSettle(const Duration(seconds: 6));

Future<void> staysOff(WidgetTester t, String key, String when) async {
  for (var i = 0; i < 120; i++) {
    await t.pump(const Duration(seconds: 5));
    expect(on(t, key), isFalse, reason: 'the switch turned itself on $when');
  }
}

Future<void> offThenOn(WidgetTester t, Server s, String key) async {
  expect(on(t, key), isTrue, reason: 'fixture');
  cut(s);
  await tapSwitch(t, key);
  expect(on(t, key), isFalse, reason: 'fixture: off works offline');
  await noticeGone(t);
  await tapSwitch(t, key);
  await noticeGone(t);
  expect(
    on(t, key),
    isFalse,
    reason: 'fixture: the refused on is shown as off',
  );
}

void main() {
  for (final (key, name, read) in names) {
    testWidgets(
      '$name: off, then a refused on without internet; internet back: it stays off here and on the server',
      (WidgetTester t) async {
        final server = Server();
        final store = Store();
        await pumpSis(t, server, store);
        await openPrivacy(t);
        await offThenOn(t, server, key);
        back(server);
        await staysOff(t, key, 'when the internet returned');
        expect(read(server), isFalse, reason: 'others see it again');
        for (final (_, _, r) in names) {
          if (r != read) expect(r(server), isTrue, reason: 'he left it on');
        }
        await endSis(t);
      },
    );

    testWidgets(
      '$name: stays off after an app restart that starts without internet',
      (WidgetTester t) async {
        final server = Server();
        final store = Store();
        await pumpSis(t, server, store);
        await openPrivacy(t);
        await offThenOn(t, server, key);
        await endSis(t);
        // Still without internet.
        final auth = await coldOffline(t, server, store);
        back(server);
        auth.last.allow();
        await t.pump(const Duration(minutes: 1));
        await t.pumpAndSettle();
        await openPrivacy(t);
        await staysOff(t, key, 'after the restart');
        expect(read(server), isFalse, reason: 'others see it again');
        for (final (_, _, r) in names) {
          if (r != read) expect(r(server), isTrue, reason: 'he left it on');
        }
        await endSis(t);
      },
    );

    testWidgets('$name: stays off after an app restart with internet', (
      WidgetTester t,
    ) async {
      final server = Server();
      final store = Store();
      await pumpSis(t, server, store);
      await openPrivacy(t);
      await offThenOn(t, server, key);
      await endSis(t);
      back(server);
      await pumpSis(t, server, store);
      await openPrivacy(t);
      await staysOff(t, key, 'after the restart');
      expect(read(server), isFalse, reason: 'others see it again');
      for (final (_, _, r) in names) {
        if (r != read) expect(r(server), isTrue, reason: 'he left it on');
      }
      await endSis(t);
    });

    testWidgets(
      'control: $name turned off once without internet arrives as off',
      (WidgetTester t) async {
        final server = Server();
        final store = Store();
        await pumpSis(t, server, store);
        await openPrivacy(t);
        cut(server);
        await tapSwitch(t, key);
        await noticeGone(t);
        back(server);
        await staysOff(t, key, 'after a single off');
        expect(read(server), isFalse, reason: 'the off never arrived');
        for (final (_, _, r) in names) {
          if (r != read) expect(r(server), isTrue, reason: 'he left it on');
        }
        await endSis(t);
      },
    );

    testWidgets(
      '$name: a refused on, then a second on the server takes: it stays on',
      (WidgetTester t) async {
        final server = Server();
        final store = Store();
        await pumpSis(t, server, store);
        await openPrivacy(t);
        await offThenOn(t, server, key);
        back(server);
        await tapSwitch(t, key);
        await noticeGone(t);
        for (var i = 0; i < 120; i++) {
          await t.pump(const Duration(seconds: 5));
          expect(
            on(t, key),
            isTrue,
            reason: 'the old off won over the second on',
          );
        }
        expect(
          read(server),
          isTrue,
          reason: 'the server never got the second on',
        );
        await endSis(t);
      },
    );
  }
}

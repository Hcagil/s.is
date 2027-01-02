// Tests for a kept "off" that cannot be read: a tap while unreadable
// should send only that switch immediately, and later reads should
// respect the tap over the older kept wish.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import '../../support/sis_ui.dart' show switchedOn;
import '../profile/switch_told_test.dart' show openPrivacy;
import 'lost_off_test.dart' show Unreadable, endSis, pumpSis, notKept;
import 'lost_switch_test.dart' show Server;
import 'lost_off_unreadable_test.dart' show held;

/// Helper to tap a switch by its key.
Future<void> tapSwitch(WidgetTester t, String key) async {
  await t.ensureVisible(find.byKey(ValueKey(key)));
  await t.tap(find.byKey(ValueKey(key)));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'a tap while the note cannot be read: only that switch is sent, at once; the kept one follows after a read',
    (WidgetTester t) async {
      final server = Server();
      final store = Unreadable()
        ..kept['u1'] = {ShareKind.presence}
        ..broken = true;
      await pumpSis(t, server, store);
      await openPrivacy(t);

      // tap the typing switch (it is on, so this turns it off)
      await tapSwitch(t, 'share-typing');

      expect(server.saves.length, 1);
      final s = server.saves.single;
      expect(
        (s.sharePresence, s.shareTyping, s.shareLastSeen),
        (null, false, null),
      );
      expect(held(server), (true, false, true));
      expect(
        notKept,
        findsOneWidget,
        reason: 'an off that cannot be stored was not told',
      );

      // wait 5 minutes, nothing should change
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(minutes: 1));
      }
      expect(server.saves.length, 1);

      // now the note becomes readable
      store.broken = false;
      for (var i = 0; i < 120; i++) {
        await t.pump(const Duration(seconds: 5));
      }

      expect(held(server), (false, false, true));
      expect(
        switchedOn(t, find.byKey(const ValueKey('share-typing'))),
        isFalse,
      );
      expect(
        switchedOn(t, find.byKey(const ValueKey('share-presence'))),
        isFalse,
      );
      expect(
        switchedOn(t, find.byKey(const ValueKey('share-last-seen'))),
        isTrue,
      );

      await endSis(t);
    },
  );

  testWidgets(
    'off and on again while the note cannot be read: the taps win over the older kept off',
    (WidgetTester t) async {
      final server = Server();
      final store = Unreadable()
        ..kept['u1'] = {ShareKind.presence}
        ..broken = true;
      await pumpSis(t, server, store);
      await openPrivacy(t);

      // tap off
      await tapSwitch(t, 'share-presence');
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 6));

      // tap on again
      await tapSwitch(t, 'share-presence');

      expect(
        server.saves
            .map((s) => (s.sharePresence, s.shareTyping, s.shareLastSeen))
            .toList(),
        [(false, null, null), (true, null, null)],
      );

      // now readable
      store.broken = false;
      for (var i = 0; i < 120; i++) {
        await t.pump(const Duration(seconds: 5));
      }

      expect(held(server), (
        true,
        true,
        true,
      ), reason: 'the old kept off came back');
      expect(
        switchedOn(t, find.byKey(const ValueKey('share-presence'))),
        isTrue,
      );

      await endSis(t);
    },
  );
}

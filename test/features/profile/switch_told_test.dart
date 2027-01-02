import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../support/fakes.dart';
import '../../support/sis_ui.dart';
import 'settings_and_menu_test.dart' hide main;

const notSent =
    "It's off on this phone, and SIS keeps trying to turn it off for others too.";
const refused =
    "\"Show when I am online\" couldn't be turned off, so others can see it. Try again.";

Future<void> openPrivacy(WidgetTester t) =>
    openSettingsPage(t, 'settings-privacy', 'Privacy');

bool online(WidgetTester t) =>
    switchedOn(t, find.byKey(const ValueKey('share-presence')));

Future<void> flip(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const ValueKey('share-presence')));
  await t.tap(find.byKey(const ValueKey('share-presence')));
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'a server error on off shows the calm notice; a second tap turns it on for good',
    (WidgetTester t) async {
      final p = ProfileFake(profile: maya)
        ..saveResult = const Err(NetworkFailure('something broke'));
      await pumpApp(t, p);
      await openPrivacy(t);
      await flip(t);
      expect(find.text(notSent), findsOneWidget);
      expect(find.textContaining('something broke'), findsNothing);
      expect(online(t), isFalse);
      // The notice sits over the top switch: let it go first.
      await t.pumpAndSettle(const Duration(seconds: 6));
      p.saveResult = null;
      await flip(t);
      await t.pumpAndSettle(const Duration(seconds: 6));
      final sent = p.saves.length;
      await t.pump(const Duration(minutes: 10));
      await t.pumpAndSettle();
      expect(p.saves.length, sent, reason: 'off was sent again after on');
      expect(p.profile.sharePresence, isTrue);
      expect(online(t), isTrue);
    },
  );

  testWidgets('a refused resend: the switch goes back and he is told', (
    WidgetTester t,
  ) async {
    final p = ProfileFake(profile: maya)
      ..saveResult = const Err(
        NetworkFailure('the network is unreachable', retryable: true),
      );
    await pumpApp(t, p);
    await openPrivacy(t);
    p.holdLoad();
    await flip(t);
    p.saveResult = const Err(DeniedFailure());
    p.releaseLoad();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(online(t), isTrue);
    expect(find.text(refused), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 6));
  });

  testWidgets(
    'refused while he is on another page: told when he sees privacy again',
    (WidgetTester t) async {
      final p = ProfileFake(profile: maya)
        ..saveResult = const Err(
          NetworkFailure('the network is unreachable', retryable: true),
        );
      await pumpApp(t, p);
      await openPrivacy(t);
      p.holdLoad();
      await flip(t);
      await t.pageBack();
      await t.pumpAndSettle();
      p.saveResult = const Err(DeniedFailure());
      p.releaseLoad();
      await t.pumpAndSettle(const Duration(seconds: 10));
      await t.tap(find.byKey(const ValueKey('settings-privacy')));
      await t.pumpAndSettle();
      expect(online(t), isTrue);
      expect(find.text(refused), findsOneWidget);
      await t.pumpAndSettle(const Duration(seconds: 6));
    },
  );
}

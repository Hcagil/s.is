// An unsent "hide my last seen" still counts while a second switch is saved.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';

import '../../support/fakes.dart';
import 'hide_last_seen_test.dart' hide main;
import 'last_seen_ui_test.dart' show longAgo, profile;

void main() {
  for (final (name, turnOff, isOff)
      in <(String, Future<void> Function(Phone), bool Function(OwnProfile))>[
        (
          'typing',
          (p) =>
              p.c.read(ownProfileProvider.notifier).setSharing(typing: false),
          (me) => !me.shareTyping,
        ),
        (
          'online',
          (p) =>
              p.c.read(ownProfileProvider.notifier).setSharing(presence: false),
          (me) => !me.sharePresence,
        ),
      ]) {
    testWidgets(
      'hiding waits to be sent, then $name is turned off: no last seen is asked or shown until both are saved',
      (t) async {
        final p = Phone(ProfileFake(profile: profile()));
        await pass(t, 1);
        expect(
          p.shown,
          contains(longAgo),
          reason: 'fixture: the time is shown',
        );
        p.me
          ..saveResult = const Err(offline)
          ..loadResult = const Err(offline);
        p.tap(on: false);
        await pass(t, 1);
        expect(
          p.me.profile.shareLastSeen,
          isTrue,
          reason: 'fixture: the hiding was not sent',
        );
        p.mark();
        p.me
          ..saveResult = null
          ..loadResult = null
          ..holdSave();
        unawaited(turnOff(p));
        await pass(t, 3);
        expect(
          p.asked.questions,
          isEmpty,
          reason: 'asked while the second switch was being saved',
        );
        p.me.releaseSave();
        bool bothSaved() => !p.me.profile.shareLastSeen && isOff(p.me.profile);
        for (var i = 0; i < 600 && !bothSaved(); i++) {
          expect(
            p.asked.questions,
            isEmpty,
            reason: 'asked before both were saved',
          );
          await pass(t, 1);
        }
        expect(bothSaved(), isTrue, reason: 'both were sent');
        await pass(t, 5);
        expect(
          p.asked.questions,
          isNot(contains(true)),
          reason: 'asked before the hiding was saved',
        );
        expect(p.shown, isNotEmpty, reason: 'fixture: frames were drawn');
        expect(p.shown, everyElement(isNull), reason: 'a time was shown');
        await end(t, p);
      },
    );
  }
}

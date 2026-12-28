// Hiding my last seen hides everyone else's: from the tap on, before the
// server answers, and after a restart. The server is asked for a time only
// once it has confirmed the switch.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/application/share_wish.dart';
import 'package:sis/features/profile/domain/share_wish.dart';

import '../../support/fakes.dart';
import 'last_seen_ui_test.dart' hide main;
import 'share_wish_support.dart' show Session, Store;

const offline = NetworkFailure('No connection', retryable: true);

/// Notes at every question whether the server had me as sharing.
class Asked extends PresenceFake {
  Asked(this.me) : super(owner: me);
  final ProfileFake me;
  final questions = <bool>[];

  @override
  Future<Result<DateTime?>> lastSeenOf(String userId) {
    questions.add(me.profile.shareLastSeen);
    return super.lastSeenOf(userId);
  }
}

class SlowStore extends Store {
  @override
  Future<Set<ShareKind>> load(String userId) async {
    await Future<void>.delayed(const Duration(seconds: 3));
    return super.load(userId);
  }
}

class BrokenStore extends Store {
  @override
  Future<Set<ShareKind>> load(String userId) async =>
      throw const FormatException('broken');
}

class Phone {
  Phone(this.me, [Store? store]) : asked = Asked(me) {
    asked.lastSeen['u2'] = longAgo;
    c = ProviderContainer.test(
      overrides: [
        presenceRepositoryProvider.overrideWithValue(asked),
        profileRepositoryProvider.overrideWithValue(me),
        chatRepositoryProvider.overrideWithValue(ChatFake()),
        sessionControllerProvider.overrideWith(Session.new),
        shareWishStoreProvider.overrideWithValue(store ?? Store()),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(ownProfileProvider, (_, _) {});
    c.listen(lastSeenProvider('u2'), (_, _) {});
    // Also when the test fails, or this phone would look into the next one.
    addTearDown(() => ended = true);
    WidgetsBinding.instance.addPersistentFrameCallback((_) {
      if (!ended) shown.add(now);
    });
  }
  final ProfileFake me;
  final Asked asked;
  late final ProviderContainer c;

  bool ended = false;

  /// What a screen shows, once per drawn frame.
  final shown = <DateTime?>[];
  DateTime? get now => c.read(lastSeenProvider('u2')).value;
  void tap({required bool on}) =>
      unawaited(c.read(ownProfileProvider.notifier).setSharing(lastSeen: on));

  /// Forgets what was shown and asked so far.
  void mark() {
    shown.clear();
    asked.questions.clear();
  }
}

Future<void> flush(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    t.binding.scheduleFrame(); // no widget here asks for one
    await t.pump(Duration.zero);
  }
}

Future<void> pass(WidgetTester t, int seconds, [void Function()? each]) async {
  for (var i = 0; i < seconds; i++) {
    t.binding.scheduleFrame();
    await t.pump(const Duration(seconds: 1));
    await flush(t);
    each?.call();
  }
}

Future<void> end(WidgetTester t, Phone p) async {
  p.ended = true;
  p.c.dispose();
  await t.pump(const Duration(minutes: 10));
}

Finder key(String k) => find.byKey(ValueKey(k));

void main() {
  testWidgets(
    'hide: the time is gone before the server answers, and nothing is asked until it has',
    (t) async {
      final p = Phone(ProfileFake(profile: profile()));
      await pass(t, 1);
      expect(p.shown, contains(longAgo), reason: 'fixture: the time is shown');
      p.me.holdSave();
      p.mark();
      p.tap(on: false);
      await flush(t);
      expect(p.now, isNull, reason: 'gone from the tap on');
      await pass(t, 5);
      expect(
        p.asked.questions,
        isEmpty,
        reason: 'asked before the server confirmed',
      );
      p.me.releaseSave();
      await pass(t, 5);
      expect(p.me.profile.shareLastSeen, isFalse);
      expect(
        p.shown,
        everyElement(isNull),
        reason: 'shown again after the tap',
      );
      expect(p.shown, isNotEmpty, reason: 'fixture: frames were drawn');
      expect(p.asked.questions, isNot(contains(true)));
      await end(t, p);
    },
  );

  testWidgets('hide refused: the switch and the time come back', (t) async {
    final p = Phone(ProfileFake(profile: profile()));
    await pass(t, 1);
    p.me
      ..holdSave()
      ..saveResult = const Err(DeniedFailure());
    p.tap(on: false);
    await flush(t);
    expect(p.now, isNull, reason: 'gone from the tap on');
    p.me.releaseSave();
    await pass(t, 5);
    expect(p.c.read(ownProfileProvider).value?.shareLastSeen, isTrue);
    expect(p.now, longAgo);
    await end(t, p);
  });

  testWidgets(
    'show: nothing is asked until the server confirmed, then the time comes',
    (t) async {
      final p = Phone(ProfileFake(profile: profile(lastSeen: false)));
      await pass(t, 1);
      expect(p.now, isNull, reason: 'fixture: hidden');
      p.me.holdSave();
      p.mark();
      p.tap(on: true);
      await pass(t, 5);
      expect(
        p.asked.questions,
        isEmpty,
        reason: 'asked before the server confirmed',
      );
      p.me.releaseSave();
      await pass(t, 5);
      expect(p.now, longAgo);
      expect(p.asked.questions, isNot(contains(false)));
      await end(t, p);
    },
  );

  testWidgets(
    'hide with no connection: nothing is shown or asked until the kept off is saved',
    (t) async {
      final p = Phone(ProfileFake(profile: profile()));
      await pass(t, 1);
      p.me
        ..saveResult = const Err(offline)
        ..loadResult = const Err(offline);
      p.mark();
      p.tap(on: false);
      await flush(t);
      expect(p.now, isNull, reason: 'gone from the tap on');
      await pass(t, 60);
      expect(
        p.me.profile.shareLastSeen,
        isTrue,
        reason: 'fixture: the server does not know',
      );
      expect(
        p.asked.questions,
        isEmpty,
        reason: 'asked while the off was waiting',
      );
      p.me
        ..saveResult = null
        ..loadResult = null;
      p.c.invalidate(ownProfileProvider);
      for (var i = 0; i < 600 && p.me.profile.shareLastSeen; i++) {
        await pass(t, 1);
      }
      expect(
        p.me.profile.shareLastSeen,
        isFalse,
        reason: 'the kept off was sent',
      );
      await pass(t, 5);
      expect(p.shown.whereType<DateTime>(), isEmpty, reason: 'shown again');
      expect(
        p.asked.questions,
        isNot(contains(true)),
        reason: 'asked before the off was saved',
      );
      await end(t, p);
    },
  );

  testWidgets(
    'the real switch on the privacy page: the chat shows no time before the server answers, and again after a refusal',
    (t) async {
      final w = World()..presence.lastSeen['u2'] = longAgo;
      await pumpApp(t, w);
      await open(t, 'c1');
      expect(status(t), longAgoLabel, reason: 'fixture');
      await t.pageBack();
      await settle(t);
      await t.tap(key('home-settings'));
      await settle(t);
      await t.tap(key('settings-privacy'));
      await settle(t);
      w.profileFake
        ..holdSave()
        ..saveResult = const Err(DeniedFailure());
      await t.tap(key('share-last-seen'));
      await settle(t);
      expect(
        w.profileFake.saves.single.shareLastSeen,
        isFalse,
        reason: 'the tap was sent',
      );
      await t.pageBack();
      await settle(t);
      await t.pageBack();
      await settle(t);
      await open(t, 'c1');
      expect(
        status(t),
        isNull,
        reason: 'hidden while the server has not answered',
      );
      w.profileFake.releaseSave();
      await t.pumpAndSettle(const Duration(seconds: 6));
      expect(status(t), longAgoLabel, reason: 'refused: the time is back');
    },
  );
}

// After a restart with a "hide my last seen" the server never got, nobody's
// last seen is shown, also before my own profile has loaded.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/application/share_wish.dart';
import 'package:sis/features/profile/domain/share_wish.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/last_session_fakes.dart';
import '../../support/video_fakes.dart';
import 'hide_last_seen_test.dart' hide main;
import 'last_seen_ui_test.dart'
    show World, config, longAgo, longAgoLabel, profile, status;
import 'share_wish_support.dart' show Store;

/// A cold start of the whole app straight into the chat list, as for every
/// member who was signed in before, and into the chat with Bob.
Future<World> coldStartIntoChat(WidgetTester t, Store store) async {
  final w = World()..presence.lastSeen['u2'] = longAgo;
  w.profileFake.holdLoad();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(ColdAuth(autoAllow: true)),
        lastSessionStoreProvider.overrideWithValue(
          MemoryLastSessionStore(marker()),
        ),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(w.chat),
        presenceRepositoryProvider.overrideWithValue(w.presence),
        profileRepositoryProvider.overrideWithValue(w.profileFake),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        shareWishStoreProvider.overrideWithValue(store),
      ],
      child: const SisApp(),
    ),
  );
  for (var i = 0; i < 50 && key('conversation-c1').evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 20));
  }
  await t.tap(key('conversation-c1'));
  await t.pump();
  return w;
}

Future<void> endApp(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 10));
}

void main() {
  testWidgets('control: with nothing kept the time is shown', (t) async {
    final p = Phone(ProfileFake(profile: profile()));
    await pass(t, 10);
    expect(p.shown, contains(longAgo));
    await end(t, p);
  });

  for (final (name, store, load) in [
    ('the profile is quick', Store.new, 'quick'),
    ('the profile comes late', Store.new, 'late'),
    ('the profile does not come', Store.new, 'never'),
    (
      'the kept off is read slowly, the profile is quick',
      SlowStore.new,
      'quick',
    ),
    (
      'the kept off is read slowly, the profile does not come',
      SlowStore.new,
      'never',
    ),
  ]) {
    testWidgets('no time in any frame: $name', (t) async {
      final me = ProfileFake(profile: profile());
      if (load != 'quick') me.holdLoad();
      final p = Phone(me, store()..kept['u1'] = {ShareKind.lastSeen});
      await pass(t, 20);
      if (load == 'late') me.releaseLoad();
      await pass(t, 60);
      expect(p.shown, isNotEmpty, reason: 'fixture: frames were drawn');
      expect(
        p.shown.whereType<DateTime>(),
        isEmpty,
        reason: 'a time was shown',
      );
      await end(t, p);
    });
  }

  testWidgets(
    'no time before the profile is there when the kept off cannot be read',
    (t) async {
      final me = ProfileFake(profile: profile())..holdLoad();
      final p = Phone(me, BrokenStore());
      await pass(t, 20);
      expect(
        p.shown.whereType<DateTime>(),
        isEmpty,
        reason: 'a time was shown',
      );
      await end(t, p);
    },
  );

  testWidgets('control: the whole app, nothing kept, shows the time', (
    t,
  ) async {
    final w = await coldStartIntoChat(t, Store());
    w.profileFake.releaseLoad();
    await t.pumpAndSettle();
    expect(status(t), longAgoLabel);
    await endApp(t);
  });

  testWidgets('the whole app, started again, never shows a time in the chat', (
    t,
  ) async {
    final w = await coldStartIntoChat(
      t,
      Store()..kept['u1'] = {ShareKind.lastSeen},
    );
    for (var i = 0; i < 150; i++) {
      if (i == 100) w.profileFake.releaseLoad();
      await t.pump(const Duration(milliseconds: 20));
      expect(
        status(t),
        isNull,
        reason: 'frame $i, the profile comes at frame 100',
      );
    }
    expect(
      find.byType(MessageScreen),
      findsOneWidget,
      reason: 'fixture: the chat is open',
    );
    expect(
      w.profileFake.profile.shareLastSeen,
      isFalse,
      reason: 'the kept off was sent',
    );
    await endApp(t);
  });
}

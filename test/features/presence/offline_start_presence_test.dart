import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/last_session_fakes.dart';
import '../../support/video_fakes.dart';
import '../../support/file_fakes.dart';

class _Network extends ProbeFake {
  _Network(super.kind);
  final _c = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => _c.stream;
  void switchTo(NetworkKind? n) {
    kind = n;
    _c.add(null);
  }
}

Future<void> pumpFrames(WidgetTester t, int count) async {
  // As the chat list does: it watches who is online.
  ProviderScope.containerOf(t.element(find.byType(SisApp)))
      .listen(onlineMembersProvider, (_, _) {});
  for (var i = 0; i < count; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  const config = RuntimeConfig(
    supabaseUrl: 'https://x.supabase.co',
    supabasePublishableKey: 'k',
    googleWebClientId: 'c',
  );

  testWidgets(
    'control: started online, others are seen and the member is announced',
    (WidgetTester t) async {
      final network = _Network(NetworkKind.wifi);
      final auth = ColdAuth(autoAllow: true);
      final profile = ProfileFake();
      final presence = PresenceFake()
        ..onlineRefusal = null
        ..typingRefusal = null;
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...videoOverrides(),
            runtimeConfigProvider.overrideWithValue(config),
            authRepositoryProvider.overrideWithValue(auth),
            lastSessionStoreProvider.overrideWithValue(
              MemoryLastSessionStore(marker()),
            ),
            updateRepositoryProvider.overrideWithValue(FakeUpdate()),
            chatRepositoryProvider.overrideWithValue(FakeChat()),
            presenceRepositoryProvider.overrideWithValue(presence),
            profileRepositoryProvider.overrideWithValue(profile),
            networkProbeProvider.overrideWithValue(network),
          ],
          child: const SisApp(),
        ),
      );
      presence.setOthersOnline({'u2'});
      await pumpFrames(t, 20);
      final container = ProviderScope.containerOf(
        t.element(find.byType(SisApp)),
      );
      expect(container.read(onlineMembersProvider), contains('u2'));
      expect(presence.announcing, isNotEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    },
  );

  testWidgets(
    'offline start: after the connection is back, online and typing work',
    (WidgetTester t) async {
      final network = _Network(null);
      final auth = ColdAuth();
      final profile = ProfileFake()
        ..loadResult = const Err(NetworkFailure('offline', retryable: true));
      final presence = PresenceFake()
        ..onlineRefusal = const NetworkFailure('offline')
        ..typingRefusal = const NetworkFailure('offline');
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...videoOverrides(),
            runtimeConfigProvider.overrideWithValue(config),
            authRepositoryProvider.overrideWithValue(auth),
            lastSessionStoreProvider.overrideWithValue(
              MemoryLastSessionStore(marker()),
            ),
            updateRepositoryProvider.overrideWithValue(FakeUpdate()),
            chatRepositoryProvider.overrideWithValue(FakeChat()),
            presenceRepositoryProvider.overrideWithValue(presence),
            profileRepositoryProvider.overrideWithValue(profile),
            networkProbeProvider.overrideWithValue(network),
          ],
          child: const SisApp(),
        ),
      );
      await pumpFrames(t, 20);
      auth.last.fail();
      await pumpFrames(t, 20);

      // Come back
      profile.loadResult = null;
      presence.onlineRefusal = null;
      presence.typingRefusal = null;
      auth.autoAllow = true;
      network.switchTo(NetworkKind.wifi);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpFrames(t, 20);

      final container = ProviderScope.containerOf(
        t.element(find.byType(SisApp)),
      );
      presence.setOthersOnline({'u2'});
      await pumpFrames(t, 20);
      expect(container.read(onlineMembersProvider), contains('u2'));
      expect(presence.announcing, isNotEmpty);
      container.listen(typingProvider, (_, _) {});
      container.read(openConversationProvider.notifier).open('c1');
      await pumpFrames(t, 20);
      expect(presence.typingIn('c1'), isNotNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    },
  );

  testWidgets(
    'offline start with sharing off: others are seen, the member is never announced',
    (WidgetTester t) async {
      final network = _Network(null);
      final auth = ColdAuth();
      final profile = ProfileFake()
        ..loadResult = const Err(NetworkFailure('offline', retryable: true))
        ..profile = const OwnProfile(
          userId: 'u1',
          displayName: 'Maya',
          tag: 'maya',
          onboardingDone: true,
          sharePresence: false,
        );
      final presence = PresenceFake()
        ..onlineRefusal = const NetworkFailure('offline')
        ..typingRefusal = const NetworkFailure('offline');
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...videoOverrides(),
            runtimeConfigProvider.overrideWithValue(config),
            authRepositoryProvider.overrideWithValue(auth),
            lastSessionStoreProvider.overrideWithValue(
              MemoryLastSessionStore(marker()),
            ),
            updateRepositoryProvider.overrideWithValue(FakeUpdate()),
            chatRepositoryProvider.overrideWithValue(FakeChat()),
            presenceRepositoryProvider.overrideWithValue(presence),
            profileRepositoryProvider.overrideWithValue(profile),
            networkProbeProvider.overrideWithValue(network),
          ],
          child: const SisApp(),
        ),
      );
      await pumpFrames(t, 20);
      auth.last.fail();
      await pumpFrames(t, 20);

      // Come back
      profile.loadResult = null;
      presence.onlineRefusal = null;
      presence.typingRefusal = null;
      auth.autoAllow = true;
      network.switchTo(NetworkKind.wifi);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpFrames(t, 20);

      final container = ProviderScope.containerOf(
        t.element(find.byType(SisApp)),
      );
      presence.setOthersOnline({'u2'});
      await pumpFrames(t, 20);
      expect(container.read(onlineMembersProvider), contains('u2'));
      expect(presence.announcing, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    },
  );

  testWidgets('control: the retry in Settings brings it back today', (
    WidgetTester t,
  ) async {
    final network = _Network(null);
    final auth = ColdAuth();
    final profile = ProfileFake()
      ..loadResult = const Err(NetworkFailure('offline', retryable: true));
    final presence = PresenceFake()
      ..onlineRefusal = const NetworkFailure('offline')
      ..typingRefusal = const NetworkFailure('offline');
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...videoOverrides(),
          runtimeConfigProvider.overrideWithValue(config),
          authRepositoryProvider.overrideWithValue(auth),
          lastSessionStoreProvider.overrideWithValue(
            MemoryLastSessionStore(marker()),
          ),
          updateRepositoryProvider.overrideWithValue(FakeUpdate()),
          chatRepositoryProvider.overrideWithValue(FakeChat()),
          presenceRepositoryProvider.overrideWithValue(presence),
          profileRepositoryProvider.overrideWithValue(profile),
          networkProbeProvider.overrideWithValue(network),
        ],
        child: const SisApp(),
      ),
    );
    await pumpFrames(t, 20);
    auth.last.fail();
    await pumpFrames(t, 20);

    // The connection is back, then the member presses retry.
    profile.loadResult = null;
    presence.onlineRefusal = null;
    presence.typingRefusal = null;
    auth.autoAllow = true;
    // Retry via Settings
    final container = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    await container.read(ownProfileProvider.notifier).retry();
    await pumpFrames(t, 20);

    expect(presence.announcing, isNotEmpty);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  });
}

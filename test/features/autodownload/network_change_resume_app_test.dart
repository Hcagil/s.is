import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/last_session_fakes.dart';
import '../../support/video_fakes.dart';
import '../../support/file_fakes.dart';
import '../chat/file_card_test.dart' show world, phone;

class _Network extends ProbeFake {
  _Network(super.kind);
  final _c = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => _c.stream;
  void switchSilently(NetworkKind? n) {
    kind = n;
  }
}

Future<void> pumpFrames(WidgetTester t, int count) async {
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
    'whole app: a waiting file starts when the app comes back on Wi‑Fi',
    (WidgetTester t) async {
      phone(t);
      final chat = world()..messagesResult = Ok([fileMessage('1')]);
      final network = _Network(NetworkKind.mobile);
      final devices = DeviceFilesFake();
      final repo = FileRepoFake(devices: devices);

      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...videoOverrides(),
            pushSourceProvider.overrideWithValue(PushSourceFake()),
            pushRegistryProvider.overrideWithValue(PushRegistryFake()),
            runtimeConfigProvider.overrideWithValue(config),
            authRepositoryProvider.overrideWithValue(ColdAuth(autoAllow: true)),
            lastSessionStoreProvider.overrideWithValue(
              MemoryLastSessionStore(marker()),
            ),
            updateRepositoryProvider.overrideWithValue(FakeUpdate()),
            chatRepositoryProvider.overrideWithValue(chat),
            presenceRepositoryProvider.overrideWithValue(PresenceFake()),
            profileRepositoryProvider.overrideWithValue(ProfileFake()),
            networkProbeProvider.overrideWithValue(network),
            attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
            chatFileRepositoryProvider.overrideWithValue(repo),
            deviceFilesProvider.overrideWithValue(devices),
            initialAutoDownloadProvider.overrideWithValue(
              const AutoDownloadSettings()
                  .withKinds(NetworkKind.wifi, {MediaKind.documents})
                  .withKinds(NetworkKind.mobile, <MediaKind>{}),
            ),
            autoDownloadStoreProvider.overrideWithValue(
              AutoDownloadStoreFake(),
            ),
          ],
          child: const SisApp(),
        ),
      );

      await pumpFrames(t, 20);
      await t.tap(find.text('Bob'));
      await pumpFrames(t, 20);
      expect(repo.downloads, isEmpty);

      // Simulate app lifecycle changes
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      network.switchSilently(NetworkKind.wifi);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await pumpFrames(t, 20);
      expect(repo.downloads, hasLength(1));

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 1));
    },
  );
}

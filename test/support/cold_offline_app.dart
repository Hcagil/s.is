import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/application/share_wish.dart';
import 'package:sis/features/profile/domain/share_wish.dart';
import 'package:sis/features/update/application/update_controller.dart';

import 'fakes.dart';
import 'last_session_fakes.dart';
import 'video_fakes.dart';

/// The app started again without internet: this phone remembers the session,
/// the sign-in check is not answered yet. Answer it with `auth.last.allow()`.
Future<ColdAuth> coldOffline(
  WidgetTester t,
  ProfileFake server,
  ShareWishStore store,
) async {
  final auth = ColdAuth();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(
          const RuntimeConfig(
            supabaseUrl: 'https://x.supabase.co',
            supabasePublishableKey: 'k',
            googleWebClientId: 'c',
          ),
        ),
        authRepositoryProvider.overrideWithValue(auth),
        lastSessionStoreProvider.overrideWithValue(
          MemoryLastSessionStore(marker()),
        ),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(FakeChat()),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(server),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        shareWishStoreProvider.overrideWithValue(store),
      ],
      child: const SisApp(),
    ),
  );
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  expect(
    find.byKey(const ValueKey('home-settings')),
    findsOneWidget,
    reason: 'fixture: the chat list opens without internet',
  );
  return auth;
}

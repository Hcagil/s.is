// test/features/admin_panels/presentation/admin_badge_after_refused_unlock_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/runtime_config.dart';

import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../../support/fakes.dart';
import '../../../support/video_fakes.dart';

import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

const config = RuntimeConfig(
  supabaseUrl: 'https://x.supabase.co',
  supabasePublishableKey: 'k',
  googleWebClientId: 'c',
);

Future<void> pumpApp(
  WidgetTester t,
  FakeAdminRepository repo, {
  FakeAdminSeenStore? seen,
  required FakeAdminUnlock unlock,
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(FakeAuth(session: true)),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(FakeChat()),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(
          ProfileFake(
            profile: const OwnProfile(
              userId: 'u1',
              displayName: 'Maya Profile',
              tag: 'maya',
              onboardingDone: true,
            ),
          ),
        ),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminSeenStoreProvider.overrideWithValue(seen ?? FakeAdminSeenStore()),
      ],
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
  expect(find.text('New chat'), findsOneWidget, reason: 'home did not open');
}

Finder badge(String n) => find.descendant(
  of: find.descendant(
    of: find.byKey(const ValueKey('home-admin')),
    matching: find.byType(Badge),
  ),
  matching: find.text(n),
);

void main() {
  for (final refused in [false, true]) {
    testWidgets(
      refused
          ? 'N6: the badge still counts after a refused unlock'
          : 'control: the badge counts new questions at home',
      (t) async {
        final seen = FakeAdminSeenStore()
          ..saved = {
            'talk': <String>{},
            'questions': <String>{},
            'tasks': <String>{},
          };
        final repo = FakeAdminRepository()
          ..fetchQueue = [
            [
              snapRow(1, 1, items: [qItem('Q-1')]),
            ],
          ];
        final unlock = FakeAdminUnlock();
        await pumpApp(t, repo, seen: seen, unlock: unlock);
        await t.pump(const Duration(milliseconds: 100));
        expect(badge('1'), findsOneWidget, reason: 'setup: one question');
        if (refused) {
          unlock.result = AdminUnlockResult.cancelled;
          await t.tap(find.byKey(const ValueKey('home-admin')));
          await t.pump();
          await t.pump(const Duration(milliseconds: 500));
          expect(unlock.calls, 1, reason: 'setup: the unlock was asked');
          if (find.byType(AdminPanelsScreen).evaluate().isNotEmpty) {
            await t.pageBack();
            await t.pump();
            await t.pump(const Duration(seconds: 1));
          }
          expect(
            find.byType(AdminPanelsScreen),
            findsNothing,
            reason: 'setup: back at home',
          );
        }
        repo.fetchQueue = [
          [
            deltaRow(2, 2, cursor: 6, items: [qItem('Q-2')]),
          ],
        ];
        for (var i = 0; i < 15; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        expect(repo.fetchQueue, isEmpty, reason: 'home still asks for news');
        expect(badge('2'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}

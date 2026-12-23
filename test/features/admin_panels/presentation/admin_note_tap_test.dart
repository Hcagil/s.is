// test/features/admin_panels/presentation/admin_note_tap_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';

import '../application/admin_fakes.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/fakes.dart';
import '../../../support/video_fakes.dart';

const config = RuntimeConfig(
  supabaseUrl: 'https://x.supabase.co',
  supabasePublishableKey: 'k',
  googleWebClientId: 'c',
);

AdminItem convItem(String id, {int seq = 1}) => AdminItem(
  id: 'c:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'topic': 'Topic $id',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    'hist_at': 1,
  },
);

Future<void> pumpApp(
  WidgetTester t,
  FakeAdminRepository repo,
  PushSourceFake push,
  FakeAdminUnlock unlock, {
  List<Override> extra = const [],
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
        pushSourceProvider.overrideWithValue(push),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(unlock),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminSeenStoreProvider.overrideWithValue(FakeAdminSeenStore()),
        ...extra,
      ],
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
  expect(find.text('New chat'), findsOneWidget, reason: 'home did not open');
}

void main() {
  testWidgets('admin:c-12 opens Admin Panels on that conversation', (t) async {
    final repo = FakeAdminRepository();
    repo.fetchQueue = [
      [
        snapRow(
          1,
          1,
          cursor: 5,
          items: [convItem('c-12'), convItem('c-7', seq: 2)],
        ),
      ],
    ];
    final push = PushSourceFake();
    final unlock = FakeAdminUnlock();

    await pumpApp(t, repo, push, unlock);

    push.openConversation('admin:c-12');
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();

    expect(find.byType(AdminPanelsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    expect(find.text('Topic c-12'), findsWidgets);
    expect(unlock.calls, 1);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('admin:c-7 opens c-7, not the first one', (t) async {
    final repo = FakeAdminRepository();
    repo.fetchQueue = [
      [
        snapRow(
          1,
          1,
          cursor: 5,
          items: [convItem('c-12'), convItem('c-7', seq: 2)],
        ),
      ],
    ];
    final push = PushSourceFake();
    final unlock = FakeAdminUnlock();

    await pumpApp(t, repo, push, unlock);

    push.openConversation('admin:c-7');
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();

    expect(find.byType(AdminPanelsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsOneWidget);
    expect(find.text('Topic c-7'), findsWidgets);
    expect(find.text('Topic c-12'), findsNothing);
    expect(unlock.calls, 1);
    await t.pumpWidget(const SizedBox());
  });

  final badPayloads = [
    'admin:',
    'admin:c-',
    'admin:c-1234567890',
    'admin:C-12',
    'admin:c-12/../x',
    'admin:c-1 2',
    'admin: c-12',
  ];

  for (final payload in badPayloads) {
    testWidgets('bad payload "$payload" shows list only', (t) async {
      final repo = FakeAdminRepository();
      repo.fetchQueue = [
        [
          snapRow(
            1,
            1,
            cursor: 5,
            items: [convItem('c-12'), convItem('c-7', seq: 2)],
          ),
        ],
      ];
      final push = PushSourceFake();
      final unlock = FakeAdminUnlock();

      await pumpApp(t, repo, push, unlock);

      push.openConversation(payload);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.pumpAndSettle();

      expect(find.byType(AdminPanelsScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
      expect(
        find.byKey(const ValueKey('admin-conv-tile-c-12')),
        findsOneWidget,
      );
      expect(unlock.calls, 1);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('admin:c-123456789 opens screen but no conversation', (t) async {
    final repo = FakeAdminRepository();
    repo.fetchQueue = [
      [
        snapRow(
          1,
          1,
          cursor: 5,
          items: [convItem('c-12'), convItem('c-7', seq: 2)],
        ),
      ],
    ];
    final push = PushSourceFake();
    final unlock = FakeAdminUnlock();

    await pumpApp(t, repo, push, unlock);

    push.openConversation('admin:c-123456789');
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();

    expect(find.byType(AdminPanelsScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
    expect(unlock.calls, 1);
    // let the 30 s wait for a conversation not yet in the feed end
    await t.pump(const Duration(seconds: 40));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('not the owner: an admin tap opens nothing and asks no unlock', (
    t,
  ) async {
    final repo = FakeAdminRepository();
    repo.statusResult = const Ok<AdminStatus?>(null);
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [convItem('c-12')]),
      ],
    ];
    final push = PushSourceFake();
    final unlock = FakeAdminUnlock();
    await pumpApp(t, repo, push, unlock);

    push.openConversation('admin:c-12');
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();

    expect(find.byType(AdminPanelsScreen), findsNothing);
    expect(unlock.calls, 0);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('locked phone: unlock cancelled, nothing opens', (t) async {
    final repo = FakeAdminRepository();
    repo.fetchQueue = [
      [
        snapRow(
          1,
          1,
          cursor: 5,
          items: [convItem('c-12'), convItem('c-7', seq: 2)],
        ),
      ],
    ];
    final push = PushSourceFake();
    final unlock = FakeAdminUnlock();
    unlock.result = AdminUnlockResult.cancelled;

    await pumpApp(t, repo, push, unlock);

    push.openConversation('admin:c-12');
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();

    expect(unlock.calls, 1);
    expect(find.byKey(const ValueKey('admin-talk-back')), findsNothing);
    expect(find.text('Topic c-12'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}

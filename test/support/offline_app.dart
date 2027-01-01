import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/staff_registry_controller.dart';
import 'package:sis/features/chat/presentation/video_player_page.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/notification_settings_controller.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/update/application/update_controller.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/drift_draft_store.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/application/share_controller.dart';
import 'package:sis/features/chat/domain/shared_content.dart';
import 'package:sis/features/chat/domain/gallery.dart';

import 'archive_fakes.dart';
import 'chat_delete_fakes.dart';
import 'drift_stores.dart';
import 'fakes.dart';
import 'file_fakes.dart';
import 'location_fakes.dart';
import 'group_settings_fakes.dart';
import 'offline_net.dart';
import 'last_session_fakes.dart';
import 'offline_auth.dart';
import 'pin_fakes.dart';
import 'sticker_fakes.dart';
import 'video_fakes.dart';
import 'waiting_app.dart' show ShrinksAtOnce;

const config = RuntimeConfig(
  supabaseUrl: 'https://x.supabase.co',
  supabasePublishableKey: 'k',
  googleWebClientId: 'c',
);
const me = Member(userId: 'u1', displayName: 'Maya');

class NetStickers extends StickerRepoFake {
  NetStickers(this.net);
  final Net net;
  @override
  Future<Result<void>> send(
    String conversationId,
    String messageId,
    String stickerId, {
    String? replyTo,
    bool forwarded = false,
  }) async {
    final f = await net.gate();
    if (f != null) return Err(f);
    net.keep(
      Message(
        id: messageId,
        conversationId: conversationId,
        senderId: 'u1',
        body: '',
        createdAt: DateTime.now(),
        stickerId: stickerId,
      ),
    );
    return const Ok(null);
  }
}

Future<void> hop(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 20));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}

/// Waits for the list's first answer. Cut the network only after it: a first
/// read that meets the dead [Net] is never answered, and the list stays empty.
Future<void> listShown(WidgetTester t) async {
  for (var i = 0; i < 100; i++) {
    await hop(t);
    final finder = find.byKey(const ValueKey('conversation-c1'));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  fail('the chat list did not come within 100 rounds');
}

/// Waits for [ok] with the app running; [what] names it when it never comes.
Future<void> until(
  WidgetTester t,
  String what,
  Future<bool> Function() ok,
) async {
  var there = false;
  for (var i = 0; i < 100; i++) {
    unawaited(ok().then((yes) => there = there || yes));
    await hop(t);
    if (there) return;
  }
  fail('$what did not come within 100 rounds');
}

/// Waits until the server's first list is on the phone, not only on the screen:
/// what a test saves before it is judged by that answer, and a restart needs it.
Future<void> listStored(WidgetTester t) async {
  await listShown(t);
  final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
  await until(t, 'the chat list on the phone', () async {
    final list = await c.read(chatListSnapshotStoreProvider).load('u1');
    return list != null && list.isNotEmpty;
  });
}

Future<NetChat> startApp(
  WidgetTester t, {
  required Net net,
  required Directory dir,
  required String key,
  required List<Conversation> rows,
  required List<Message> history,
  SendQueueStore Function(SendQueueStore)? wrapQueue,
  DraftStore Function(DraftStore)? wrapDrafts,
  ShareIntake? share,
  SharedVideoImporter? importer,
  Gallery? gallery,
  NetChat Function(Net net)? chatOf,
  Stream<void>? rejoined,
  List<Override> extra = const [],
  PushSourceFake? push,
}) async {
  // locale lines from pumpList
  t.platformDispatcher.localesTestValue = [const Locale('tr')];
  addTearDown(t.platformDispatcher.clearLocalesTestValue);
  // Tall screen, so the lazy chat list builds every bubble.
  t.view.physicalSize = const Size(800, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final chat = (chatOf?.call(net) ?? NetChat(net))
    ..conversationsResult = Ok(rows)
    ..messagesResult = Ok(history);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        runtimeConfigProvider.overrideWithValue(config),
        // A cold start: the session check goes over the same dead network.
        authRepositoryProvider.overrideWithValue(OfflineAuth(net)),
        lastSessionStoreProvider.overrideWithValue(
          MemoryLastSessionStore(marker()),
        ),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(chat),
        if (rejoined != null)
          realtimeRejoinedProvider.overrideWithValue(rejoined),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(
          ProfileFake(
            profile: const OwnProfile(
              userId: 'u1',
              displayName: 'Maya',
              tag: 'maya',
              onboardingDone: true,
            ),
          ),
        ),
        notificationSettingsRepositoryProvider.overrideWithValue(
          NotificationSettingsFake(),
        ),
        chatArchiveRepositoryProvider.overrideWithValue(ChatArchiveFake()),
        pushSourceProvider.overrideWithValue(push ?? PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        notificationExplainerStoreProvider.overrideWithValue(
          NotificationExplainerStoreFake(shown: true),
        ),
        chatPinRepositoryProvider.overrideWithValue(ChatPinFake()),
        chatDeleteRepositoryProvider.overrideWithValue(
          ChatDeleteFake(chat: chat),
        ),
        groupSettingsRepositoryProvider.overrideWithValue(GroupSettingsFake()),
        staffRegistryRepositoryProvider.overrideWithValue(StaffRegistryFake()),
        deviceVideosProvider.overrideWithValue(ShrinksAtOnce(dir.path)),
        videoPlaybackFactoryProvider.overrideWithValue(
          VideoPlaybackFactoryFake(),
        ),
        videoSharerProvider.overrideWithValue(VideoSharerFake()),
        videoSurfaceProvider.overrideWithValue((_) => const SizedBox()),
        ...driftStoreOverrides(dir, key),
        // A place never gets through, so it stays waiting.
        ...locationOverrides(
          share: FakeLocationShare()..gate = Completer<void>(),
        ),
        sendQueueStoreProvider.overrideWith((ref) {
          final store = DriftSendQueueStore(
            ref.watch(messageStoreProvider) as DriftMessageStore,
          );
          return wrapQueue?.call(store) ?? store;
        }),
        if (share != null) shareIntakeProvider.overrideWithValue(share),
        if (importer != null)
          sharedVideoImporterProvider.overrideWithValue(importer),
        if (gallery != null) ...[
          galleryProvider.overrideWithValue(gallery),
          externalPickerProvider.overrideWithValue(ExternalPickerFake()),
        ],
        draftStoreProvider.overrideWith((ref) {
          final store = DriftDraftStore(
            ref.watch(messageStoreProvider) as DriftMessageStore,
          );
          return wrapDrafts?.call(store) ?? store;
        }),
        deviceFilesProvider.overrideWithValue(
          DeviceFilesFake(onDisk: true, root: '${dir.path}/kept'),
        ),
        chatFileRepositoryProvider.overrideWithValue(NetFiles(net)),
        stickerRepositoryProvider.overrideWithValue(NetStickers(net)),
        recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
        ...extra,
      ],
      child: const SisApp(),
    ),
  );
  // The real database opens over several turns of the real clock.
  await hop(t);
  await hop(t);
  await hop(t);
  return chat;
}

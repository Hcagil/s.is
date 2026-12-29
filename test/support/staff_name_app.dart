import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/share_controller.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/group_colors.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_content.dart';
import 'package:sis/features/chat/domain/staff_registry.dart';
import 'package:sis/features/notifications/application/notification_settings_controller.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/notifications/domain/notification_settings.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/update/application/update_controller.dart';

import 'archive_fakes.dart';
import 'chat_delete_fakes.dart';
import 'fakes.dart';
import 'pin_fakes.dart';
import 'video_fakes.dart';

/// The whole app with one staff chat, one normal group and one 1:1 chat.
/// Made-up names only.
const staffEn = 'Staff group one';
const staffTr = 'Örnek İş Odası';
const groupTitle = 'Örnek İş Odası Bahçe';
const staffId = 's1';
const groupId = 'g1';
const bobId = 'c1';
const me = Member(userId: 'u1', displayName: 'Maya');
const bob = Member(userId: 'ub', displayName: 'Bob Stone');

StaffRegistry staffNames() => const StaffRegistry({
  'staff_a': StaffChat(
    'staff_a',
    titleEn: staffEn,
    titleTr: staffTr,
    commands: [],
  ),
});

Finder byKey(String key) => find.byKey(ValueKey(key));

DateTime ago(int minutes) =>
    DateTime.now().toUtc().subtract(Duration(minutes: minutes));

List<Conversation> staffRows({
  bool staffPinned = false,
  bool staffArchived = false,
}) => [
  Conversation(
    id: bobId,
    other: bob,
    lastMessage: 'hi',
    lastMessageAt: ago(1),
    lastSenderId: 'ub',
  ),
  Conversation(
    id: groupId,
    title: groupTitle,
    senders: const {'ub': GroupVoice('Bob Stone', 0)},
    lastMessage: 'hi',
    lastMessageAt: ago(2),
    lastSenderId: 'ub',
  ),
  Conversation(
    id: staffId,
    title: 'raw',
    isAdminChat: true,
    staffKey: 'staff_a',
    senders: const {'ub': GroupVoice('Bob Stone', 0)},
    lastMessage: 'hi',
    lastMessageAt: ago(3),
    lastSenderId: 'ub',
    pinned: staffPinned,
    archived: staffArchived,
  ),
];

Message hit(String id, String chat, String body, int minutes) => Message(
  id: id,
  conversationId: chat,
  senderId: 'ub',
  body: body,
  createdAt: ago(minutes),
);

ChatFake staffChatFake({bool staffPinned = false, bool staffArchived = false}) {
  final chat = ChatFake()
    ..conversationsResult = Ok(
      staffRows(staffPinned: staffPinned, staffArchived: staffArchived),
    );
  chat.history[staffId] = [hit('m-staff', staffId, 'zebra in staff', 3)];
  chat.history[groupId] = [hit('m-group', groupId, 'zebra in group', 2)];
  chat.history[bobId] = [hit('m-bob', bobId, 'zebra with bob', 1)];
  return chat;
}

Future<ChatFake> pumpStaffApp(
  WidgetTester t, {
  required StaffRegistryFake staff,
  Locale locale = const Locale('tr'),
  ChatFake? chat,
  List<Mute> mutes = const [],
  ShareIntake? share,
}) async {
  final used = chat ?? staffChatFake();
  t.platformDispatcher.localesTestValue = [locale];
  addTearDown(t.platformDispatcher.clearLocalesTestValue);
  t.view.physicalSize = const Size(500, 1600);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(staff: staff),
        runtimeConfigProvider.overrideWithValue(
          const RuntimeConfig(
            supabaseUrl: 'https://x.supabase.co',
            supabasePublishableKey: 'k',
            googleWebClientId: 'c',
          ),
        ),
        authRepositoryProvider.overrideWithValue(
          FakeAuth(session: true, member: me),
        ),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(used),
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
          NotificationSettingsFake(mutes: mutes),
        ),
        chatArchiveRepositoryProvider.overrideWithValue(ChatArchiveFake()),
        chatPinRepositoryProvider.overrideWithValue(ChatPinFake()),
        chatDeleteRepositoryProvider.overrideWithValue(ChatDeleteFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        notificationExplainerStoreProvider.overrideWithValue(
          NotificationExplainerStoreFake(shown: true),
        ),
        if (share != null) shareIntakeProvider.overrideWithValue(share),
      ],
      child: const SisApp(),
    ),
  );
  await t.pumpAndSettle();
  return used;
}

Future<void> searchList(WidgetTester t, String text) async {
  await t.enterText(
    find.descendant(
      of: byKey('list-search-field'),
      matching: find.byType(EditableText),
      matchRoot: true,
    ),
    text,
  );
  await t.pump(const Duration(milliseconds: 400));
  await t.pumpAndSettle();
}

/// Every text drawn inside [f].
List<String> textsIn(WidgetTester t, Finder f) => [
  for (final w in t.widgetList<RichText>(
    find.descendant(of: f, matching: find.byType(RichText), matchRoot: true),
  ))
    w.text.toPlainText(),
];

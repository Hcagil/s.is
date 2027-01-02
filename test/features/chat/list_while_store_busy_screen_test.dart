// What the person sees on the chat list while the phone's store is busy.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/busy_aware_store.dart';
import 'package:sis/features/chat/domain/chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/video_fakes.dart';
import '../profile/settings_and_menu_test.dart' show config, maya;
import 'list_while_store_busy_test.dart' hide main;

/// The saved list behind a store that is busy until told otherwise. Each ask
/// takes 2 s while busy, as the real one does.
class BusyList implements ChatListSnapshotStore, BusyAwareSnapshotStore {
  bool busy = true;
  final saved = [conv('c1', alice, 'old'), conv('c2', carol, 'carol old')];

  @override
  Future<({({List<Conversation> list, List<Message> push})? saved})?>
  loadUnlessBusy(String ownerId) async {
    if (busy) {
      await Future<void>.delayed(const Duration(seconds: 2));
      return null;
    }
    return (saved: (list: saved, push: const <Message>[]));
  }

  @override
  Future<List<Conversation>?> load(String ownerId) async =>
      (await loadUnlessBusy(ownerId))?.saved?.list;

  @override
  Future<void> save(String ownerId, List<Conversation> conversations) async {}

  @override
  Future<void> clear() async {}
}

List<String> texts(WidgetTester t) => [
  for (final w in t.widgetList<Text>(find.byType(Text)))
    w.data ?? w.textSpan?.toPlainText() ?? '',
];

Future<void> startApp(
  WidgetTester t,
  ChatFake chat,
  ChatListSnapshotStore list,
) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...videoOverrides(),
        runtimeConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(FakeAuth(session: true)),
        updateRepositoryProvider.overrideWithValue(FakeUpdate()),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        profileRepositoryProvider.overrideWithValue(ProfileFake(profile: maya)),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        pushRegistryProvider.overrideWithValue(PushRegistryFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        chatListSnapshotStoreProvider.overrideWithValue(list),
      ],
      child: const SisApp(),
    ),
  );
}

void main() {
  testWidgets('control: nothing saved and no chats shows the empty text', (
    t,
  ) async {
    await startApp(
      t,
      ChatFake(),
      BusyList()
        ..busy = false
        ..saved.clear(),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('No '), findsWidgets, reason: '${texts(t)}');
  });

  testWidgets(
    'no connection, the store busy for 10 s: no error and no "no chats", then the chats',
    (t) async {
      final list = BusyList();
      await startApp(t, offlineChat(), list);
      final waiting = <String>{};
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 100));
        waiting.addAll(texts(t));
        expect(
          waiting.where((x) => x.contains('No ') || x.contains('Try again')),
          isEmpty,
          reason: 'after ${i * 100} ms: ${texts(t)}',
        );
      }
      list.busy = false;
      for (var i = 0; i < 60; i++) {
        await t.pump(const Duration(milliseconds: 100));
        expect(
          texts(t).where((x) => x.contains('No ') || x.contains('Try again')),
          isEmpty,
          reason: '${texts(t)}',
        );
      }
      expect(
        find.byKey(const ValueKey('conversation-c1')),
        findsOneWidget,
        reason: 'waiting: $waiting, now: ${texts(t)}',
      );
      expect(find.byKey(const ValueKey('conversation-c2')), findsOneWidget);
    },
  );
}

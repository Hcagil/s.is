// test/features/chat/list_catches_up_after_network_test.dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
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
import 'list_while_store_busy_screen_test.dart' show BusyList, texts;
import 'list_while_store_busy_test.dart' show conv, alice, carol, offline;

import 'package:sis/core/failure.dart';

/// The server: a new row is stored whether or not the phone can hear of it.
class Server extends ChatFake {
  Server() : super(self: 'me', latency: const Duration(milliseconds: 50));
  bool down = false;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    if (down) {
      calls.add('conversations');
      return const Err(offline);
    }
    return super.conversations();
  }

  @override
  Future<Result<Stream<Message>>> incomingAll() async {
    if (down) return const Err(offline);
    return super.incomingAll();
  }

  void sentToMe(String id, String body, int minute) {
    final current = (conversationsResult as Ok<List<Conversation>>).value;
    final other = id == 'c1' ? alice : carol;
    final rows = [
      for (final c in current)
        if (c.id != id)
          c
        else
          Conversation(
            id: c.id,
            other: c.other,
            lastMessage: body,
            lastMessageAt: DateTime.utc(2026, 3, 1, 10, minute),
            lastSenderId: other.userId,
            unread: c.unread + 1,
          ),
    ];
    rows.sort((a, b) => b.lastMessageAt!.compareTo(a.lastMessageAt!));
    conversationsResult = Ok(rows);
  }
}

Future<void> wait(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds * 10; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> startApp(
  WidgetTester t,
  Server chat,
  Stream<void> rejoined,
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
        realtimeRejoinedProvider.overrideWithValue(rejoined),
      ],
      child: const SisApp(),
    ),
  );
}

void shows(WidgetTester t, String body) {
  expect(texts(t), contains(body), reason: texts(t).join(' | '));
  expect(texts(t), contains('1'), reason: texts(t).join(' | '));
}

double y(WidgetTester t, String s) => t.getTopLeft(find.text(s)).dy;

void main() {
  testWidgets('control: coming back to the app shows the new message', (
    t,
  ) async {
    final chat = Server();
    chat.conversationsResult = Ok([
      conv('c1', alice, 'alice old'),
      conv('c2', carol, 'carol old'),
    ]);
    final rejoined = StreamController<void>.broadcast();
    await startApp(
      t,
      chat,
      rejoined.stream,
      BusyList()
        ..busy = false
        ..saved.clear(),
    );
    await wait(t, 3);
    expect(texts(t), contains('carol old'));
    chat.sentToMe('c2', 'carol new', 0);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await wait(t, 8);
    shows(t, 'carol new');
    expect(y(t, 'carol new') < y(t, 'alice old'), isTrue);
    await t.pumpWidget(const SizedBox());
    await wait(t, 1);
  });

  testWidgets(
    'the live channel comes back with the list in front: the row catches up',
    (t) async {
      final chat = Server();
      chat.conversationsResult = Ok([
        conv('c1', alice, 'alice old'),
        conv('c2', carol, 'carol old'),
      ]);
      final rejoined = StreamController<void>.broadcast();
      await startApp(
        t,
        chat,
        rejoined.stream,
        BusyList()
          ..busy = false
          ..saved.clear(),
      );
      await wait(t, 3);
      chat.down = true;
      chat.sentToMe('c2', 'carol new', 0);
      await wait(t, 3);
      chat.down = false;
      rejoined.add(null);
      await wait(t, 8);
      shows(t, 'carol new');
      expect(y(t, 'carol new') < y(t, 'alice old'), isTrue);
      for (var i = 0; i < 20; i++) {
        await wait(t, 1);
        expect(texts(t), contains('carol new'));
        expect(texts(t), isNot(contains('carol old')));
      }
      await t.pumpWidget(const SizedBox());
      await wait(t, 1);
    },
  );

  testWidgets('two chats got messages while away', (t) async {
    final chat = Server();
    chat.conversationsResult = Ok([
      conv('c1', alice, 'alice old'),
      conv('c2', carol, 'carol old'),
    ]);
    final rejoined = StreamController<void>.broadcast();
    await startApp(
      t,
      chat,
      rejoined.stream,
      BusyList()
        ..busy = false
        ..saved.clear(),
    );
    await wait(t, 3);
    chat.down = true;
    chat.sentToMe('c1', 'alice new', 0);
    chat.sentToMe('c2', 'carol new', 1);
    await wait(t, 3);
    chat.down = false;
    rejoined.add(null);
    await wait(t, 8);
    shows(t, 'carol new');
    shows(t, 'alice new');
    expect(texts(t).where((x) => x == '1').length, 2);
    expect(y(t, 'carol new') < y(t, 'alice new'), isTrue);
    await t.pumpWidget(const SizedBox());
    await wait(t, 1);
  });

  testWidgets(
    'the first ask after the return fails: the next one follows by itself',
    (t) async {
      final chat = Server();
      chat.conversationsResult = Ok([
        conv('c1', alice, 'alice old'),
        conv('c2', carol, 'carol old'),
      ]);
      final rejoined = StreamController<void>.broadcast();
      await startApp(
        t,
        chat,
        rejoined.stream,
        BusyList()
          ..busy = false
          ..saved.clear(),
      );
      await wait(t, 3);
      chat.down = true;
      chat.sentToMe('c2', 'carol new', 0);
      rejoined.add(null);
      await wait(t, 3);
      chat.down = false;
      await wait(t, 10);
      shows(t, 'carol new');
      expect(y(t, 'carol new') < y(t, 'alice old'), isTrue);
      await t.pumpWidget(const SizedBox());
      await wait(t, 1);
    },
  );

  testWidgets(
    'opened without a connection, the network returns: the row catches up',
    (t) async {
      final chat = Server();
      chat.down = true;
      chat.conversationsResult = Ok([
        conv('c1', alice, 'old'),
        conv('c2', carol, 'carol old'),
      ]);
      final rejoined = StreamController<void>.broadcast();
      await startApp(t, chat, rejoined.stream, BusyList()..busy = false);
      await wait(t, 10);
      expect(texts(t), contains('carol old'));
      chat.sentToMe('c2', 'carol new', 0);
      chat.down = false;
      await wait(t, 15);
      shows(t, 'carol new');
      expect(y(t, 'carol new') < y(t, 'old'), isTrue);
      await t.pumpWidget(const SizedBox());
      await wait(t, 1);
    },
  );

  testWidgets('a message sent after the return shows up', (t) async {
    final chat = Server();
    chat.conversationsResult = Ok([
      conv('c1', alice, 'alice old'),
      conv('c2', carol, 'carol old'),
    ]);
    final rejoined = StreamController<void>.broadcast();
    await startApp(
      t,
      chat,
      rejoined.stream,
      BusyList()
        ..busy = false
        ..saved.clear(),
    );
    await wait(t, 3);
    chat.down = true;
    chat.sentToMe('c2', 'carol new', 0);
    await wait(t, 3);
    chat.down = false;
    rejoined.add(null);
    await wait(t, 8);
    shows(t, 'carol new');
    chat.deliver(
      Message(
        id: 'late',
        conversationId: 'c1',
        senderId: alice.userId,
        body: 'alice later',
        createdAt: DateTime.utc(2026, 3, 1, 11),
      ),
    );
    await wait(t, 3);
    shows(t, 'alice later');
    expect(y(t, 'alice later') < y(t, 'carol new'), isTrue);
    await t.pumpWidget(const SizedBox());
    await wait(t, 1);
  });
}

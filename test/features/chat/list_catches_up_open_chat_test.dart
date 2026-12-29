// ignore_for_file: avoid_print

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../../support/fakes.dart';
import '../../support/peer_key_fakes.dart' show MemoryMessageStore;
import '../../support/video_fakes.dart';
import '../profile/settings_and_menu_test.dart' show config, maya;
import 'list_while_store_busy_screen_test.dart' show BusyList;
import 'list_while_store_busy_test.dart' show conv, alice, carol, offline;
import 'list_catches_up_after_network_test.dart' show Server, wait;

Message msg(String id, String body, int minute) => Message(
  id: id,
  conversationId: 'c1',
  senderId: alice.userId,
  body: body,
  createdAt: DateTime.utc(2026, 3, 1, 10, minute),
);

class OpenServer extends Server {
  int failMessages = 0;
  int failedMessages = 0;
  int failFeed = 0;
  int failedFeed = 0;
  int feedReads = 0;
  final missed = <Message>[];

  @override
  Future<Result<List<Message>>> messages(String id) async {
    if (down || (id == 'c1' && failMessages > 0)) {
      if (!down) failMessages--;
      failedMessages++;
      calls.add('messages:$id');
      return const Err(offline);
    }
    return super.messages(id);
  }

  @override
  Future<Result<Stream<Message>>> incoming(String id) async {
    if (down) return const Err(offline);
    return super.incoming(id);
  }

  @override
  Future<Result<ChangeCursor?>> newestChange() async => down
      ? const Err(offline)
      : Ok(ChangeCursor(DateTime.utc(2026, 3, 1, 9), 'seed'));

  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    feedReads++;
    if (down || failFeed > 0) {
      if (!down) {
        failFeed--;
        failedFeed++;
      }
      return const Err(offline);
    }
    final rows = [
      for (final m in missed)
        if (m.createdAt.isAfter(cursor.updatedAt)) m,
    ];
    return Ok(
      ChangePage(
        rows,
        rows.isEmpty ? null : ChangeCursor(rows.last.createdAt, rows.last.id),
      ),
    );
  }

  void miss(String id, String body, int minute) {
    final m = msg(id, body, minute);
    loseRealtime();
    deliver(m);
    missed.add(m);
  }
}

class CursorStore extends MemoryMessageStore {
  ChangeCursor? saved;
  @override
  Future<ChangeCursor?> cursor() async => saved;
  @override
  Future<void> saveCursor(ChangeCursor c) async => saved = c;
  @override
  Future<StoredSync?> syncState(String id) async =>
      const StoredSync(complete: true);
}

Future<(OpenServer, StreamController<void>)> start(
  WidgetTester t, {
  MessageStore? store,
}) async {
  final chat = OpenServer();
  chat.conversationsResult = Ok([
    conv('c1', alice, 'first words'),
    conv('c2', carol, 'carol old'),
  ]);
  chat.history['c1'] = [msg('m1', 'first words', 0)];
  final rejoined = StreamController<void>.broadcast();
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
        chatListSnapshotStoreProvider.overrideWithValue(
          BusyList()
            ..busy = false
            ..saved.clear(),
        ),
        realtimeRejoinedProvider.overrideWithValue(rejoined.stream),
        if (store != null) messageStoreProvider.overrideWithValue(store),
      ],
      child: const SisApp(),
    ),
  );
  await wait(t, 3);
  return (chat, rejoined);
}

Future<void> openChat(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('conversation-c1')));
  await wait(t, 3);
  expect(find.textContaining('first words', findRichText: true), findsWidgets);
}

bool seen() => find
    .textContaining('missed words', findRichText: true)
    .evaluate()
    .isNotEmpty;

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await wait(t, 1);
}

Future<int?> secondsUntilSeen(WidgetTester t, int max) async {
  for (var s = 1; s <= max; s++) {
    await wait(t, 1);
    if (seen()) return s;
  }
  return null;
}

void main() {
  testWidgets(
    'open chat: its own read fails once after the return, the message still appears',
    (t) async {
      final (chat, rejoined) = await start(t);
      await openChat(t);
      chat.miss('m2', 'missed words', 1);
      expect(seen(), isFalse);
      chat.failMessages = 1;
      rejoined.add(null);
      final at = await secondsUntilSeen(t, 45);
      print('A appeared at $at');
      expect(chat.failedMessages, 1);
      expect(at, isNotNull);
      expect(at, lessThanOrEqualTo(20));
      await close(t);
    },
  );

  testWidgets('control: a second join signal brings it', (t) async {
    final (chat, rejoined) = await start(t);
    await openChat(t);
    chat.miss('m2', 'missed words', 1);
    expect(seen(), isFalse);
    chat.failMessages = 1;
    rejoined.add(null);
    await wait(t, 2);
    expect(chat.failedMessages, 1);
    expect(seen(), isFalse);
    rejoined.add(null);
    await wait(t, 3);
    expect(seen(), isTrue);
    await close(t);
  });

  testWidgets(
    'open chat: joined again while the server is down, the server is back 3 s later',
    (t) async {
      final (chat, rejoined) = await start(t);
      await openChat(t);
      chat.down = true;
      chat.miss('m2', 'missed words', 1);
      rejoined.add(null);
      await wait(t, 3);
      expect(seen(), isFalse);
      chat.down = false;
      final at = await secondsUntilSeen(t, 10);
      expect(at, isNotNull);
      await close(t);
    },
  );

  testWidgets(
    'the store sync fails once after the return, the message still reaches the phone store',
    (t) async {
      final store = CursorStore();
      final (chat, rejoined) = await start(t, store: store);
      expect(store.saved, isNotNull);
      chat.miss('m2', 'missed words', 1);
      final before = chat.feedReads;
      chat.failFeed = 1;
      rejoined.add(null);
      await wait(t, 20);
      expect(chat.failedFeed, 1);
      expect(
        chat.feedReads,
        greaterThan(before + 1),
        reason: 'the feed is asked again',
      );
      expect(store.rows.keys, contains('m2'));
      await close(t);
    },
  );
}

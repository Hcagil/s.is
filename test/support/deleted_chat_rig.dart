import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/message_store.dart';

import 'group_settings_fakes.dart';

import 'chat_delete_fakes.dart';
import 'drift_stores.dart';
import 'store_spy.dart';
import 'fakes.dart';
import 'video_fakes.dart';
import '../features/chat/data/store/store_harness.dart';

const maya = Member(userId: 'u1', displayName: 'Maya');
const bora = Member(userId: 'u2', displayName: 'Bora');

class Session extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(maya);
  void become(SessionState s) => state = AsyncData(s);
}

/// ChatFake whose older page can be held. The answer is taken when asked.
class Server extends ChatFake {
  Server() : super(self: 'u1');
  Completer<void>? holdDelete;
  int deleteAsked = 0;
  @override
  Future<Result<void>> deleteForEveryone(Message message) async {
    deleteAsked++;
    final held = holdDelete;
    if (held != null) await held.future;
    return const Ok(null);
  }

  Completer<void>? holdBefore;
  int beforeAsked = 0;
  List<Message> feed = [];
  Completer<void>? holdChanges;
  int changesAsked = 0;

  @override
  Future<Result<ChangeCursor?>> newestChange() async =>
      Ok(ChangeCursor(DateTime.utc(2026), 'old1'));

  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    changesAsked++;
    final answer = feed;
    feed = [];
    final held = holdChanges;
    if (held != null) await held.future;
    return Ok(
      ChangePage(
        answer,
        answer.isEmpty
            ? null
            : ChangeCursor(DateTime.utc(2026, 3), answer.last.id),
      ),
    );
  }

  @override
  Future<Result<List<Message>>> messagesBefore(
    String conversationId,
    DateTime before, {
    int limit = 500,
  }) async {
    // rows = (history[conversationId] ?? const <Message>[]) where !createdAt.isAfter(before);
    // keep only the LAST `limit`;
    final all = history[conversationId] ?? const <Message>[];
    final filtered = all.where((m) => !m.createdAt.isAfter(before)).toList();
    final start = filtered.length - limit;
    final answer = start > 0 ? filtered.sublist(start) : filtered;
    beforeAsked++;
    final localHold = holdBefore;
    if (localHold != null) await localHold.future;
    return Ok(answer);
  }
}

List<Message> rows(String word, int n, {String conv = 'c1'}) => List.generate(
  n,
  (i) => Message(
    id: '$word$i',
    conversationId: conv,
    senderId: 'u2',
    body: '$word $i',
    createdAt: DateTime.utc(2026, 1, 1).add(Duration(minutes: i)),
  ),
);

const chatC1 = Conversation(id: 'c1', other: bora);
const chatG1 = Conversation(id: 'g1', title: 'Hikers', other: bora);

class Phone {
  Phone(
    Directory dir,
    String key, [
    List<Override> session = const [],
    MessageStore Function(DriftMessageStore)? wrap,
    Override? queue,
  ]) {
    chat.conversationsResult = const Ok([chatC1, chatG1]);
    chat.history['c1'] = rows('zebrafish', 120);
    chat.history['g1'] = rows('hiker', 2, conv: 'g1');
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(queue: queue),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        ...session,
        if (session.isEmpty)
          sessionControllerProvider.overrideWith(Session.new),
        groupSettingsRepositoryProvider.overrideWithValue(groups),
        chatDeleteRepositoryProvider.overrideWithValue(del),
        if (wrap == null)
          ...driftStoreOverrides(dir, key)
        else ...[
          messageStoreProvider.overrideWith((ref) {
            final real = driftStore(
              ref.watch(currentUserIdProvider) ?? '',
              dir,
              key,
            );
            ref.onDispose(real.close);
            return wrap(real);
          }),
          ...driftStoreOverrides(dir, key).skip(1),
        ],
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(conversationListProvider, (_, _) {});
    c.listen(chatDeleteProvider, (_, _) {});
    c.listen(messagesProvider, (_, _) {});
  }

  final groups = GroupSettingsFake();

  final chat = Server();
  late final del = ChatDeleteFake(chat: chat);
  late final ProviderContainer c;

  DriftMessageStore get store {
    final s = c.read(messageStoreProvider);
    return (s is SpyStore ? s.inner : s) as DriftMessageStore;
  }

  List<String> shown() => [
    for (final m in c.read(messagesProvider).value ?? const <Message>[]) m.body,
  ];
  Future<List<String>> stored(String conv) async => [
    for (final m in await store.newest(conv, limit: 500)) m.body,
  ];
  Future<List<Message>> found(String q) => store.search(q);
  void open(String conv) =>
      c.read(openConversationProvider.notifier).open(conv);

  /// How much of the old text is left, in the three places it can show.
  Future<Map<String, int>> leftovers(String word) async => {
    'screen': shown().where((b) => b.startsWith(word)).length,
    'store': (await stored('c1')).where((b) => b.startsWith(word)).length,
    'search': (await found(word)).length,
  };

  MessagesController get messages => c.read(messagesProvider.notifier);

  /// Maya opens c1 and the newest page is on screen and in the store.
  Future<void> openC1() async {
    await c.read(sessionControllerProvider.future);
    open('c1');
    await until('c1 on screen', () => shown().length >= 50);
    await until('c1 stored', () async => (await stored('c1')).length >= 50);
  }

  /// Sign out, then Bora signs in on the same phone. Set chat.history and chat.conversationsResult BEFORE calling.
  Future<void> boraSignsIn() async {
    final s = c.read(sessionControllerProvider.notifier) as Session;
    s.become(const SignedOut());
    await quiet();
    s.become(const Allowed(bora));
    await until('bora is in', () => c.read(currentUserIdProvider) == 'u2');
    await store.conversationIds();
    await quiet();
  }

  /// Delete chat c1 through the app; waits out the real 5 s undo window and the list reload.
  Future<void> deleteC1() async {
    c.read(chatDeleteProvider.notifier).start([chatC1]);
    await until('server delete', () => del.calls.contains('hide:c1'));
    await quiet();
  }
}

Future<void> quiet() => Future<void>.delayed(const Duration(seconds: 1));

/// Polls every 20 ms; calls fail('fixture: $what') after 60 s.
Future<void> until(String what, FutureOr<bool> Function() done) async {
  const interval = Duration(milliseconds: 20);
  const timeout = Duration(seconds: 60);
  final start = DateTime.now();
  while (true) {
    if (await done()) return;
    if (DateTime.now().difference(start) > timeout) {
      fail('fixture: $what');
    }
    await Future<void>.delayed(interval);
  }
}

Future<Phone> startPhone([List<Override> session = const []]) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final p = Phone(h.dir, key, session);
  addTearDown(() => quit(p.c));
  return p;
}

// The chat list, started without a connection while another connection holds the phone's database file.
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/chat/domain/pending_push_messages.dart';
import 'package:sis/features/chat/application/pending_push_messages_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:sis/features/crypto/data/push_inbox_writer.dart';

import '../../support/drift_stores.dart';
import '../../support/fakes.dart';
import '../../support/store_spy.dart' show eventually;
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart';

/// Public helpers for other test files
const me = Member(userId: 'me', displayName: 'Maya');
const alice = Member(
  userId: 'a11ce000-0000-4000-8000-000000000001',
  displayName: 'Alice',
);
const carol = Member(
  userId: 'ca401000-0000-4000-8000-000000000002',
  displayName: 'Carol',
);

class SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

Conversation conv(String id, Member other, String text, {int unread = 0}) =>
    Conversation(
      id: id,
      other: other,
      lastMessage: text,
      lastMessageAt: DateTime.utc(2026, 3, 1, 9),
      lastSenderId: other.userId,
      unread: unread,
    );

class Pending implements PendingPushMessages {
  Pending(this.lines);
  final List<Message> lines;
  final owners = <String>[];
  @override
  Future<List<Message>> pendingPushMessages(String ownerId) async {
    owners.add(ownerId);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return lines;
  }
}

const offline = NetworkFailure('No connection', retryable: true);

/// A second connection holds the file, as another process would.
sql.Database lock(StoreHarness h, String key) {
  final f = sql.sqlite3.open(storeFileIn(h.dir).path);
  f.execute('PRAGMA key = "x\'$key\'";');
  f.select('SELECT count(*) FROM sqlite_master');
  f.execute('BEGIN EXCLUSIVE');
  return f;
}

void unlock(sql.Database f) {
  f.execute('ROLLBACK');
  f.close();
}

Future<void> saveList(StoreHarness h, String key) async {
  final s = driftStore('me', h.dir, key);
  await DriftChatListSnapshotStore(s)
      .save('me', [conv('c1', alice, 'old'), conv('c2', carol, 'carol old')]);
  await s.close();
}

typedef Run = ({
  ProviderContainer c,
  List<AsyncValue<List<Conversation>>> seen,
});

Run startSis(
  StoreHarness h,
  String key,
  ChatFake chat, {
  List<Message> pending = const [],
}) {
  final c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(),
      chatRepositoryProvider.overrideWithValue(chat),
      presenceRepositoryProvider.overrideWithValue(PresenceFake()),
      sessionControllerProvider.overrideWith(SignedIn.new),
      pushSourceProvider.overrideWithValue(PushSourceFake()),
      pendingPushMessagesProvider.overrideWithValue(Pending(pending)),
      ...driftStoreOverrides(h.dir, key),
    ],
  );
  addTearDown(() => quit(c));
  c.listen(currentUserIdProvider, (_, _) {});
  final seen = <AsyncValue<List<Conversation>>>[];
  c.listen(
    conversationListProvider,
    (_, next) => seen.add(next),
    fireImmediately: true,
  );
  return (c: c, seen: seen);
}

ChatFake offlineChat() =>
    ChatFake(latency: const Duration(milliseconds: 2))
      ..conversationsResult = const Err(offline);

String? preview(Run r, String id) =>
    r.seen.last.value?.where((x) => x.id == id).firstOrNull?.lastMessage;

void main() {
  late StoreHarness h;
  late String key;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
  });

  test('no connection, the store busy for 10 s when SIS starts: loading, then the saved chats with what the notifications brought', () async {
    await saveList(h, key);
    expect(
      writePushInbox(
        path: storeFileIn(h.dir).path,
        keyHex: key,
        conversationId: 'c1',
        messageId: '00000000-0000-4000-8000-0000000000f1',
        peerUserId: alice.userId,
        body: 'from push',
        sealed: 'ab' * 32,
        receivedAtMicros: DateTime.utc(2026, 3, 1, 10).microsecondsSinceEpoch,
        budgetMs: 3000,
      ),
      'saved',
    );
    final f = lock(h, key);
    addTearDown(() {
      try {
        unlock(f);
      } catch (_) {}
    });

    final r = startSis(
      h,
      key,
      offlineChat(),
      pending: [
        Message(
          id: '00000000-0000-4000-8000-0000000000f2',
          conversationId: 'c2',
          senderId: carol.userId,
          body: 'from pending',
          createdAt: DateTime.utc(2026, 3, 1, 11),
        ),
      ],
    );

    await Future<void>.delayed(const Duration(seconds: 10));

    expect(r.seen, isNotEmpty);
    expect(
      r.seen.where((s) => s.hasError || !s.isLoading),
      isEmpty,
      reason: 'only loading while busy: ${r.seen}',
    );

    unlock(f);
    await eventually(
      () => r.seen.last.value?.length == 2,
      timeout: const Duration(seconds: 20),
      reason: 'saved chats show',
    );
    await Future<void>.delayed(const Duration(seconds: 2));

    expect(
      r.seen.where((s) => s.hasError),
      isEmpty,
      reason: 'no error page: ${r.seen}',
    );
    expect(
      r.seen.where((s) => s is AsyncData && s.value!.isEmpty),
      isEmpty,
      reason: 'no "no chats yet": ${r.seen}',
    );
    expect(r.seen.last.value?.map((x) => x.id).toSet(), {
      'c1',
      'c2',
    }, reason: '${r.seen}');
    expect(preview(r, 'c1'), 'from push');
    expect(preview(r, 'c2'), 'from pending');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'no connection, the store free, nothing saved: the error page',
    () async {
      final r = startSis(h, key, offlineChat());

      await eventually(
        () => r.seen.last.hasError && !r.seen.last.isLoading,
        timeout: const Duration(seconds: 8),
        reason: 'error page appears',
      );
      expect(r.seen.last.error, offline);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('no connection, a broken store: the error page', () async {
    await Directory(storeFileIn(h.dir).path).create();
    final r = startSis(h, key, offlineChat());

    await eventually(
      () => r.seen.last.hasError && !r.seen.last.isLoading,
      timeout: const Duration(seconds: 8),
      reason: 'error page appears',
    );
    expect(r.seen.last.error, offline);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('no connection, busy and then nothing saved: the error page only once the store answered', () async {
    final s = driftStore('me', h.dir, key);
    await DriftChatListSnapshotStore(s).load('me');
    await s.close();

    final f = lock(h, key);
    addTearDown(() {
      try {
        unlock(f);
      } catch (_) {}
    });

    final r = startSis(h, key, offlineChat());

    await Future<void>.delayed(const Duration(seconds: 10));

    expect(
      r.seen.where((s) => s.hasError || !s.isLoading),
      isEmpty,
      reason: 'still loading while busy: ${r.seen}',
    );

    unlock(f);
    await eventually(
      () => r.seen.last.hasError && !r.seen.last.isLoading,
      timeout: const Duration(seconds: 20),
      reason: 'error page appears after unlock',
    );
    expect(r.seen.last.error, offline);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'the server refuses while the store is busy: told while it is still busy',
    () async {
      await saveList(h, key);
      final f = lock(h, key);
      addTearDown(() {
        try {
          unlock(f);
        } catch (_) {}
      });

      final r = startSis(
        h,
        key,
        ChatFake(latency: const Duration(milliseconds: 2))
          ..conversationsResult = const Err(DeniedFailure()),
      );

      await eventually(
        () => r.seen.last.hasError && !r.seen.last.isLoading,
        timeout: const Duration(seconds: 8),
        reason: 'error page appears',
      );
      expect(r.seen.last.error, isA<DeniedFailure>());
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

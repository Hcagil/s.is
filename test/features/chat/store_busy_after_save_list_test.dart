@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/notifications/application/push_controller.dart';

import '../../support/drift_stores.dart';
import '../../support/fakes.dart';
import '../../support/store_asked.dart';
import '../../support/store_spy.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart';

import 'package:sqlite3/sqlite3.dart' as sql;

class _Feed extends ChatFake {
  _Feed() : super(latency: const Duration(milliseconds: 1));

  final log = <(Message, ChangeCursor)>[];

  void change(Message m, DateTime when) =>
      log.add((m, ChangeCursor(when, m.id)));

  ChangeCursor get newest => log.last.$2;

  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    await Future<void>.delayed(latency);
    final rows = log
        .where((e) => e.$2.updatedAt.isAfter(cursor.updatedAt))
        .take(limit)
        .toList();
    return Ok(
      ChangePage([
        for (final e in rows) e.$1,
      ], rows.isEmpty ? null : rows.last.$2),
    );
  }

  @override
  Future<Result<ChangeCursor?>> newestChange() async {
    await Future<void>.delayed(latency);
    return Ok(log.isEmpty ? null : newest);
  }
}

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'me', displayName: 'Me'));
}

Future<void> until(String what, FutureOr<bool> Function() done) async {
  for (var i = 0; i < 1500; i++) {
    if (await done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('timeout waiting for $what');
}

class _LockAfterSave extends SpyStore {
  _LockAfterSave(super.inner);
  void Function()? afterSave;
  @override
  upsertAll(List<Message> messages, {DeleteStamp? askedAt}) async {
    final Future<dynamic> saving = super.upsertAll(messages, askedAt: askedAt);
    final dynamic kept = await saving;
    final hook = afterSave;
    if (hook != null && messages.any((m) => m.id == 'c1-new')) {
      afterSave = null;
      hook();
    }
    return kept;
  }
}

void main() {
  late StoreHarness h;
  late String key;
  late _Feed feed;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    feed = _Feed();
  });

  DriftMessageStore realStore() => DriftMessageStore(
    ownerId: 'me',
    file: () async => h.file,
    key: () async => key,
    deleteKey: () async {},
  );

  Future<void> seed() async {
    final s = realStore();
    await s.reconcilePage(
      'c1',
      [
        msg('c1-gone', t: 1, body: 'zebrafish plan'),
        msg('c1-edit', t: 2, body: 'before edit'),
      ],
      asked: await s.heldIds('c1'),
      reachedStart: true,
    );
    await s.saveCursor(ChangeCursor(at(100), 'c1-edit'));
    await s.close();
  }

  Future<
    (
      ProviderContainer,
      _LockAfterSave,
      StreamController<void>,
      StreamController<String>,
    )
  >
  boot() async {
    late _LockAfterSave store;
    final rejoined = StreamController<void>.broadcast();
    final pushed = StreamController<String>.broadcast();
    final c = ProviderContainer(
      overrides: [
        chatRepositoryProvider.overrideWithValue(feed),
        sessionControllerProvider.overrideWith(_Session.new),
        ...videoOverrides(),
        messageStoreProvider.overrideWith((ref) {
          final real = realStore();
          ref.onDispose(real.close);
          return store = _LockAfterSave(real);
        }),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        realtimeRejoinedProvider.overrideWithValue(rejoined.stream),
        foregroundPushProvider.overrideWithValue(pushed.stream),
      ],
    );
    addTearDown(() => quit(c));
    addTearDown(() => rejoined.close());
    addTearDown(() => pushed.close());
    c.listen(liveCatchUpProvider, (_, _) {});
    c.listen(conversationListProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    c.read(messageStoreProvider);
    return (c, store, rejoined, pushed);
  }

  sql.Database lock() {
    final f = sql.sqlite3.open(h.file.path);
    f.execute('PRAGMA key = "x\'$key\'";');
    f.select('SELECT count(*) FROM sqlite_master');
    f.execute('BEGIN EXCLUSIVE');
    return f;
  }

  for (final busy in [false, true]) {
    test(
      busy
          ? 'store busy right after the page is saved: the list still gets the new preview and unread'
          : 'control: the list gets the new preview and unread',
      () async {
        await seed();
        feed.conversationsResult = Ok([
          Conversation(
            id: 'c1',
            lastMessage: 'old words',
            lastMessageAt: at(100),
          ),
        ]);
        final (c, store, rejoined, pushed) = await boot();
        await Future<void>.delayed(const Duration(seconds: 2));
        Conversation chat() => c
            .read(conversationListProvider)
            .value!
            .firstWhere((x) => x.id == 'c1');
        expect(
          chat().lastMessage,
          'old words',
          reason: 'fixture: old preview first',
        );
        expect(chat().unread, 0, reason: 'fixture: nothing unread first');
        feed.change(msg('c1-new', t: 500, body: 'fresh words'), at(500));
        sql.Database? file;
        var locked = false;
        if (busy) {
          store.afterSave = () {
            file = lock();
            locked = true;
          };
        }
        pushed.add('c1');
        await Future<void>.delayed(const Duration(seconds: 12));
        if (busy) {
          expect(locked, isTrue, reason: 'fixture: the store was never locked');
          file!.execute('ROLLBACK');
          file!.close();
        }
        await Future<void>.delayed(const Duration(seconds: 25));
        expect(
          chat().lastMessage,
          'fresh words',
          reason: 'the list still shows the old preview',
        );
        expect(chat().unread, 1, reason: 'the unread count did not move');
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  }
}

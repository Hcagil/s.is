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

  void serverChanges() {
    feed.change(
      msg('c1-gone', t: 1, body: '', deletion: MessageDeletion.placeholder),
      at(200),
    );
    feed.change(msg('c1-edit', t: 2, body: 'after edit'), at(201));
    feed.change(msg('c1-new', t: 300, body: 'later'), at(300));
    feed.conversationsResult = Ok([
      Conversation(id: 'c1', lastMessageAt: at(300)),
    ]);
  }

  Future<
    (
      ProviderContainer,
      SpyStore,
      StreamController<void>,
      StreamController<String>,
    )
  >
  boot() async {
    late SpyStore spy;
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
          return spy = SpyStore(real);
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
    return (c, spy, rejoined, pushed);
  }

  sql.Database lock() {
    final f = sql.sqlite3.open(h.file.path);
    f.execute('PRAGMA key = "x\'$key\'";');
    f.select('SELECT count(*) FROM sqlite_master');
    f.execute('BEGIN EXCLUSIVE');
    return f;
  }

  for (final how in ['push', 'resume']) {
    test(
      'store busy at a $how, then free: everything arrives without a touch',
      () async {
        await seed();
        serverChanges();
        final (c, store, rejoined, pushed) = await boot();
        await Future<void>.delayed(const Duration(seconds: 2));
        feed.change(msg('c1-busy', t: 500, body: 'busy'), at(500));
        final file = lock();
        if (how == 'push') {
          pushed.add('c1');
        } else {
          c.read(resumeCatchUpProvider)();
        }
        await Future<void>.delayed(const Duration(seconds: 12));
        file.execute('ROLLBACK');
        file.close();
        await Future<void>.delayed(const Duration(seconds: 25));
        final ids = [
          for (final m in await store.newest('c1', limit: 100)) m.id,
        ];
        expect(
          ids,
          contains('c1-busy'),
          reason: 'never arrived after the store was free',
        );
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  }
}

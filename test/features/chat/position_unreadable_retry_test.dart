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
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/drift_stores.dart';
import '../../support/fakes.dart';
import '../../support/store_asked.dart';
import '../../support/store_spy.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart';

/// The server's account-wide change log, oldest change first.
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

  final older = <String, List<Message>>{};

  @override
  Future<Result<List<Message>>> messages(String id) async {
    return Ok([...older[id] ?? const <Message>[]]);
  }

  @override
  Future<Result<List<Message>>> messagesBefore(
    String conversationId,
    DateTime before, {
    int limit = 500,
  }) async {
    return Ok([
      for (final m in older[conversationId] ?? const <Message>[])
        if (!m.createdAt.isAfter(before)) m,
    ]);
  }
}

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'me', displayName: 'Me'));
}

/// Spy that fails once on cursor read and records failures.
class _Spy extends SpyStore {
  _Spy(super.inner);
  bool armed = false;
  Completer<void>? gate;
  int failed = 0;

  @override
  Future<ChangeCursor?> cursor() async {
    if (armed) {
      armed = false;
      if (gate != null) await gate!.future;
      failed++;
      throw const StoreWriteException();
    }
    return super.cursor();
  }
}

Future<void> until(String what, FutureOr<bool> Function() done) async {
  for (var i = 0; i < 1500; i++) {
    if (await done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('timeout waiting for $what');
}

Future<List<String>> ids(SpyStore s, String conv) async => [
  for (final m in await s.newest(conv, limit: 100)) m.id,
];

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

  /// Chat c1, complete, with two rows, and the catch-up position at minute 100.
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

  /// A started app; overrides added for presence, realtime and push.
  Future<(ProviderContainer, _Spy, StreamController<void>)> boot() async {
    late _Spy spy;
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
          return spy = _Spy(real);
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
    return (c, spy, rejoined);
  }

  test(
    'a run asked while the position could not be read is still done',
    () async {
      await seed();
      feed.change(msg('c1-new', t: 300, body: 'later'), at(300));
      feed.conversationsResult = Ok([
        Conversation(id: 'c1', lastMessageAt: at(300)),
      ]);
      final (c, store, rejoined) = await boot();
      await Future<void>.delayed(const Duration(seconds: 2));
      store.gate = Completer<void>();
      store.armed = true;
      final sync = c.read(storeSyncProvider);
      final first = sync.run();
      await until('first asked', () => !store.armed);
      feed.change(msg('c1-queued', t: 400, body: 'queued'), at(400));
      final second = sync.run();
      store.gate!.complete();
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(
        await ids(store, 'c1'),
        contains('c1-queued'),
        reason: 'the queued run was lost',
      );
      await first;
      await second;
    },
  );

  test('the history fill comes with the retry', () async {
    feed.older['c2'] = [msg('c2-old', conv: 'c2', t: 5, body: 'old one')];
    feed.conversationsResult = Ok([
      Conversation(id: 'c1', lastMessageAt: at(300)),
      Conversation(id: 'c2', lastMessageAt: at(5)),
    ]);
    await seed();
    feed.change(msg('c1-new', t: 300, body: 'later'), at(300));
    final (c, store, rejoined) = await boot();
    await Future<void>.delayed(const Duration(seconds: 2));
    store.armed = true;
    rejoined.add(null);
    await until('failed once', () => store.failed == 1);
    await Future<void>.delayed(const Duration(seconds: 20));
    expect(
      await ids(store, 'c2'),
      contains('c2-old'),
      reason: 'history never filled',
    );
  });
}

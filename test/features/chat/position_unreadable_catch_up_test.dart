// The on-phone store cannot be read once at the start of the catch-up: edits
// and "deleted for everyone" made before still arrive on a later pass.
// Real encrypted store; only the key read fails, once.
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
}

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'me', displayName: 'Me'));
}

/// Spy that fails once on cursor read and records failures.
class _Spy extends SpyStore {
  _Spy(super.inner);
  bool failOnce = false;
  int failed = 0;

  @override
  Future<ChangeCursor?> cursor() async {
    if (failOnce) {
      failOnce = false;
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

  /// What the server did after that position.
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

  Future<void> runScenario(bool broken) async {
    await seed();
    serverChanges();
    final (c, store, rejoined) = await boot();
    await Future<void>.delayed(const Duration(seconds: 2));
    // boot's own round is over
    store.failOnce = broken;
    feed.change(msg('c1-new2', t: 400, body: 'after failure'), at(400));
    rejoined.add(null);
    if (broken) {
      await until('failed once', () => store.failed == 1);
    }
    await Future<void>.delayed(const Duration(seconds: 20));
    final rows = await store.newest('c1', limit: 100);
    expect(
      rows.map((m) => m.id),
      contains('c1-new2'),
      reason: 'the failed round was never asked again',
    );
  }

  test('control: a rejoin brings the new row', () async {
    await runScenario(false);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('the catch-up position cannot be read once: asked again without anything else happening', () async {
    await runScenario(true);
  }, timeout: const Timeout(Duration(seconds: 90)));
}

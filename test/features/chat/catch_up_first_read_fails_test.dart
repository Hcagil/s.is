// The on-phone store cannot be read once at the start of the catch-up: edits
// and "deleted for everyone" made before still arrive on a later pass.
// Real encrypted store; only the key read fails, once.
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

import 'package:sqlite3/sqlite3.dart' as sql;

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

/// Forwards to the real store; arms the failure for the first cursor read.
class _Spy extends SpyStore {
  _Spy(super.inner, this.arm);
  final void Function() arm;
  int cursorReads = 0;
  sql.Database Function()? lock;
  int locked = 0;

  @override
  Future<ChangeCursor?> cursor() async {
    if (cursorReads++ == 0) arm();
    final take = lock;
    if (take == null) return super.cursor();
    lock = null;
    locked++;
    final raw = take();
    try {
      return await super.cursor();
    } finally {
      raw.execute('ROLLBACK');
      raw.close();
    }
  }
}

void main() {
  late StoreHarness h;
  late String key;
  late _Feed feed;
  var failNext = false;
  var failed = 0;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    feed = _Feed();
    failNext = false;
    failed = 0;
  });

  DriftMessageStore realStore() => DriftMessageStore(
    ownerId: 'me',
    file: () async => h.file,
    key: () async {
      if (failNext) {
        failNext = false;
        failed++;
        throw Exception('key storage unavailable');
      }
      return key;
    },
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

  sql.Database lockFile() {
    final raw = sql.sqlite3.open(h.file.path);
    raw.execute('PRAGMA key = "x\'$key\'";');
    raw.select('SELECT count(*) FROM sqlite_master');
    raw.execute('BEGIN EXCLUSIVE');
    return raw;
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

  /// A started app; [failFirstRead] breaks the first cursor read.
  Future<(ProviderContainer, _Spy)> boot({required bool failFirstRead}) async {
    late _Spy spy;
    final c = ProviderContainer(
      overrides: [
        chatRepositoryProvider.overrideWithValue(feed),
        sessionControllerProvider.overrideWith(_Session.new),
        ...videoOverrides(),
        messageStoreProvider.overrideWith((ref) {
          final real = realStore();
          ref.onDispose(real.close);
          return spy = _Spy(real, () => failNext = failFirstRead);
        }),
      ],
    );
    addTearDown(() => quit(c));
    c.listen(currentUserIdProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    c.read(messageStoreProvider);
    return (c, spy);
  }

  Future<void> pass(ProviderContainer c) =>
      c.read(storeSyncProvider).run().timeout(const Duration(seconds: 20));

  Future<void> arrived(SpyStore store) async {
    final rows = await store.newest('c1', limit: 100);
    expect(
      rows.where((m) => m.id == 'c1-gone' && !m.isDeleted),
      isEmpty,
      reason: 'deleted for everyone never arrived',
    );
    expect(
      await store.search('zebrafish'),
      isEmpty,
      reason: 'deleted text still searchable',
    );
    expect(
      rows.where((m) => m.id == 'c1-edit').single.body,
      'after edit',
      reason: 'the edit never arrived',
    );
  }

  test('the store cannot be read once at the start: the deletion and the edit still arrive', () async {
    await seed();
    serverChanges();
    final (c, store) = await boot(failFirstRead: true);
    await pass(c);
    expect(failed, 1, reason: 'fixture: the first cursor read hit the failure');
    expect(
      await store.newest('c1'),
      isNotEmpty,
      reason: 'fixture: the store is readable again',
    );
    await pass(c);
    await arrived(store);
  });

  test('the store is busy when the position is read: the pass stops, saves '
      'nothing, the next pass brings the deletion', () async {
    await seed();
    serverChanges();
    final (c, store) = await boot(failFirstRead: false);
    expect(await store.newest('c1'), isNotEmpty, reason: 'fixture: open');
    store.lock = lockFile;
    try {
      await c
          .read(storeSyncProvider)
          .run()
          .timeout(const Duration(seconds: 60));
    } catch (_) {}
    expect(
      store.locked,
      1,
      reason: 'fixture: the position was read while busy',
    );
    final saved = await store.inner.cursor();
    expect(saved?.id, 'c1-edit', reason: 'the busy pass saved a position');
    expect(saved!.updatedAt.isAtSameMomentAs(at(100)), isTrue);
    await pass(c);
    await arrived(store);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('control: a healthy start brings the deletion and the edit', () async {
    await seed();
    serverChanges();
    final (c, store) = await boot(failFirstRead: false);
    await pass(c);
    expect(failed, 0);
    await arrived(store);
  });

  test('control: a truly empty store starts at the newest position', () async {
    serverChanges();
    final (c, store) = await boot(failFirstRead: false);
    await pass(c);
    final saved = await store.cursor();
    expect(saved?.id, 'c1-new');
    expect(saved!.updatedAt.isAtSameMomentAs(at(300)), isTrue);
  });
}

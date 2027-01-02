import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/store_asked.dart';
import 'data/store/store_harness.dart';

class FailOnce extends QueryInterceptor {
  bool Function(String sql, List<Object?> args)? when;
  int failed = 0;
  final seen = <String>[];

  void _check(String sql, List<Object?> args) {
    if (when == null) return;
    seen.add(sql);
    if (failed == 0 && when!(sql, args)) {
      failed++;
      throw StateError('write failed');
    }
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    _check(statement, args);
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    _check(statement, args);
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    _check(statement, args);
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    _check(statement, args);
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (statement.startsWith('INSERT') ||
        statement.startsWith('DELETE') ||
        statement.startsWith('UPDATE')) {
      _check(statement, args);
    }
    return super.runSelect(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) async {
    for (final a in statements.arguments) {
      _check(statements.statements[a.statementIndex], a.arguments);
    }
    return super.runBatched(executor, statements);
  }
}

bool noteWrite(String sql, List<Object?> args) =>
    args.any((a) => '$a'.startsWith('erase:'));

bool rowRemoval(String sql, List<Object?> args) =>
    sql.toUpperCase().startsWith('DELETE') && sql.contains('messages');

Message msg(String id, {String? path, MessageDeletion? deletion}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'u2',
  body: '',
  createdAt: DateTime.utc(2026, 1, 1),
  attachmentPath: path,
  deletion: deletion,
);

Future<(DriftMessageStore, FailOnce)> boot() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final fail = FailOnce();
  final store = DriftMessageStore(
    ownerId: 'u1',
    file: () async => h.file,
    key: () async => key,
    deleteKey: () async {},
    interceptor: fail,
  );
  addTearDown(store.close);
  await store.upsertAll([msg('v0', path: 'c1/v0.png')]);
  return (store, fail);
}

Future<List<String>> notes(DriftMessageStore store) => store.run<List<String>>(
  <String>[],
  (db) async =>
      (await db
              .customSelect("SELECT key FROM meta WHERE key LIKE 'erase:%'")
              .get())
          .map((r) => r.read<String>('key'))
          .toList(),
);

Future<bool> kept(DriftMessageStore s) async {
  final msgs = await s.newest('c1');
  return msgs.any((m) => m.id == 'v0' && m.attachmentPath != null);
}

bool rowWrite(String sql, List<Object?> args) {
  return sql.contains('INTO "messages"') && args.contains('v0');
}

void road(
  String name,
  Future<void> Function(DriftMessageStore s) act, {
  Future<void> Function(DriftMessageStore s)? prepare,
  bool Function(String sql, List<Object?> args) removal = rowRemoval,
}) {
  test('$name: control, the row goes and the note is written', () async {
    final (store, fail) = await boot();
    await prepare?.call(store);
    await act(store);
    expect(await kept(store), isFalse);
    expect(await notes(store), isNotEmpty);
  });

  for (final (label, match) in [
    ('the note write fails', noteWrite),
    ('the row removal fails', removal),
  ]) {
    test('$name: $label, so nothing changes', () async {
      final (store, fail) = await boot();
      await prepare?.call(store);
      fail.when = match;
      try {
        await act(store);
      } catch (_) {}
      fail.when = null;
      expect(fail.failed, 1, reason: '${fail.seen}');
      expect(await kept(store), isTrue);
      expect(await notes(store), isEmpty);
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('page: a failed write of another row keeps the vanished rows and writes no note', () async {
    final (store, fail) = await boot();
    fail.when = (sql, args) =>
        sql.contains('INTO "messages"') && args.contains('other1');
    try {
      await store.writePage(
        [msg('v0', deletion: MessageDeletion.vanished)],
        [msg('other1')],
      );
    } catch (_) {}
    fail.when = null;
    expect(fail.failed, 1, reason: '${fail.seen}');
    expect(await kept(store), isTrue);
    expect(await store.messageIds('c1'), isNot(contains('other1')));
    expect(await notes(store), isEmpty);
  });

  road('remove', (s) => s.remove('v0'));
  road(
    'page',
    (s) => s.writePage([msg('v0', deletion: MessageDeletion.vanished)], []),
  );
  road('chat delete', (s) => s.deleteConversation('c1'));
  road('markVanished', (s) => s.markVanished('v0', 'c1'));
  road(
    'extendOlder',
    (s) => s.extendOlder('c1', [
      msg('v0', deletion: MessageDeletion.vanished),
    ], reachedStart: false),
    removal: rowWrite,
    prepare: (s) async {
      await s.reconcilePage(
        'c1',
        [
          Message(
            id: 'z',
            conversationId: 'c1',
            senderId: 'u2',
            body: 'later',
            createdAt: DateTime.utc(2026, 1, 2),
          ),
        ],
        asked: await s.heldIds('c1'),
        reachedStart: false,
      );
    },
  );
}

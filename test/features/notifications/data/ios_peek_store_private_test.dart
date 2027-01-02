@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/push_inbox_writer.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';

import '../../chat/data/store/store_harness.dart';
import 'peek_c_build.dart';

final _sealed = 'c0ffee' * 10 + 'abcd';

typedef _SaveC = Int32 Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Int64,
);
typedef _Save = int Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  int,
);

final _libc = DynamicLibrary.process();
final _calloc = _libc
    .lookupFunction<
      Pointer<Void> Function(IntPtr, IntPtr),
      Pointer<Void> Function(int, int)
    >('calloc');
final _free = _libc
    .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
      'free',
    );

Pointer<Uint8> _c(String? s) {
  if (s == null) return nullptr;
  final b = utf8.encode(s);
  final p = _calloc(b.length + 1, 1).cast<Uint8>();
  p.asTypedList(b.length).setAll(0, b);
  return p;
}

const _null = '\u0000null';

class _PickleKey implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late _Save save;
  late _Save plain;
  late _Save groupSave;
  late String lockTool;
  late StoreHarness h;
  late String key;
  final opened = <DriftMessageStore>[];

  setUpAll(() async {
    final so = await buildPeekLib();
    final lib = DynamicLibrary.open(so);
    save = lib.lookupFunction<_SaveC, _Save>('sis_peek_save_private');
    plain = lib.lookupFunction<_SaveC, _Save>('sis_peek_save');
    groupSave = lib.lookupFunction<_SaveC, _Save>('sis_peek_save_group');
    File(so).deleteSync();
    lockTool = await buildLockTool();
  });

  tearDownAll(() {
    if (File(lockTool).existsSync()) File(lockTool).deleteSync();
  });

  DriftMessageStore open() {
    final s = h.open(owner: 'bob', key: key);
    opened.add(s);
    return s;
  }

  int write({
    String? path,
    String? keyHex,
    String conv = 'c1',
    String id = 'n1',
    String peer = 'alice',
    String body = 'merhaba',
    String? sealed,
    _Save? fn,
    int t = 5,
  }) {
    String? n(String s) => s == _null ? null : s;
    final args = [
      _c(n(path ?? h.file.path)),
      _c(n(keyHex ?? key)),
      _c(n(conv)),
      _c(n(id)),
      _c(n(peer)),
      _c(n(body)),
      nullptr, // a text
      _c(n(sealed ?? _sealed)),
    ];
    try {
      return (fn ?? save)(
        args[0],
        args[1],
        args[2],
        args[3],
        args[4],
        args[5],
        args[6],
        args[7],
        at(t).microsecondsSinceEpoch,
      );
    } finally {
      for (final a in args) {
        if (a != nullptr) _free(a.cast());
      }
    }
  }

  sql.Database raw() {
    final db = sql.sqlite3.open(h.file.path);
    db.execute("PRAGMA key = \"x'$key'\";");
    return db;
  }

  List<Map<String, Object?>> rawRows() {
    final db = raw();
    try {
      return [
        for (final r in db.select('SELECT * FROM push_inbox')) {...r},
      ];
    } finally {
      db.close();
    }
  }

  Future<int?> held([String c = 'c1']) async {
    final s = open();
    final d = await DriftSecurityCodeStore(
      store: s,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    ).heldSince(c);
    await s.close();
    return d?.microsecondsSinceEpoch;
  }

  final far = DateTime.utc(9999).microsecondsSinceEpoch;
  int us(int t) => at(t).microsecondsSinceEpoch;

  Future<(Process, StreamIterator<String>)> otherProcessHolds(int ms) async {
    final p = await Process.start(lockTool, [
      h.file.path,
      key,
      'hold',
      '$ms',
      'IMMEDIATE',
    ]);
    final lines = StreamIterator(
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    expect(await lines.moveNext(), isTrue);
    expect(lines.current, 'locked');
    return (p, lines);
  }

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    opened.clear();
    final app = open();
    await DriftChatListSnapshotStore(app).save('bob', const [
      Conversation(
        id: 'c1',
        other: Member(userId: 'alice', displayName: 'Alice'),
      ),
    ]);
    await app.close();
    addTearDown(() async {
      for (final o in opened) {
        await o.close();
      }
    });
  });

  test('private save: 0, one row, far-future mark, read by the app', () async {
    expect(write(), 0);
    expect(rawRows(), hasLength(1));
    expect(await held(), far);
  });

  test('a private save never moves a server time already kept', () async {
    final s = open();
    await DriftSecurityCodeStore(
      store: s,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    ).markHeld('c1', at(5));
    await s.close();
    expect(write(t: 2), 0);
    expect(write(id: 'n2', t: 9), 0);
    expect(await held(), us(5));
  });

  test('a replay is skipped and leaves the far-future mark', () async {
    expect(write(), 0);
    expect(write(t: 1), 3);
    expect(await held(), far);
  });

  test('skipped (3): no row; only the unknown chat is marked', () async {
    expect(write(conv: 'c9'), 3);
    final s = open();
    await s.upsertAll([msg('r1', sender: 'alice')]);
    await s.close();
    expect(write(id: 'r1'), 3);
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
    expect(await held('c9'), far);
  });

  test('busy (2): no row, no mark', () async {
    final (p, _) = await otherProcessHolds(5000);
    final code = write();
    p.kill();
    await p.exitCode;
    expect(code, 2);
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
  });

  test('mark blocked: 4 and no row', () async {
    final db = raw();
    db.execute(
      "CREATE TRIGGER no_mark_i BEFORE INSERT ON meta WHEN new.key LIKE 'held:%' BEGIN SELECT RAISE(ABORT, 'no mark'); END",
    );
    db.execute(
      "CREATE TRIGGER no_mark_u BEFORE UPDATE ON meta WHEN new.key LIKE 'held:%' BEGIN SELECT RAISE(ABORT, 'no mark'); END",
    );
    db.close();
    expect(write(), 4);
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
  });

  test('a group save marks the chat and that it is a group, and only a chat '
      'with no partner takes the row', () async {
    String? every(String chat) {
      final db = raw();
      try {
        return db
            .select('SELECT value FROM meta WHERE key = ?', [
              'held:every:$chat',
            ])
            .map((r) => r.values.first as String)
            .firstOrNull;
      } finally {
        db.close();
      }
    }

    // c1 is a private chat here: nothing of a group gets in.
    expect(write(fn: groupSave), 3);
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
    expect(every('c1'), isNull);
    final db = raw();
    db.execute("UPDATE conversations SET json = '{}' WHERE id = 'c1'");
    db.close();
    expect(write(fn: groupSave), 0);
    expect(rawRows(), hasLength(1));
    expect(await held(), far);
    expect(every('c1'), '$far');
    // A group this phone does not know yet: no row, both marks.
    expect(write(fn: groupSave, conv: 'g9', id: 'n9'), 3);
    expect(every('g9'), isNotNull);
  });

  test('plain save (sis_peek_save): row, no mark', () async {
    expect(write(fn: plain), 0);
    expect(rawRows(), hasLength(1));
    expect(await held(), isNull);
  });

  test('C and the Android writer spell the same far-future time', () async {
    expect(write(), 0);
    final fromC = await held();
    final db = raw();
    db.execute("DELETE FROM meta WHERE key = 'held:c1'");
    db.close();
    expect(
      writePushInbox(
        path: h.file.path,
        keyHex: key,
        conversationId: 'c1',
        messageId: 'n2',
        peerUserId: 'alice',
        body: 'x',
        sealed: _sealed,
        receivedAtMicros: us(5),
        budgetMs: 3000,
      ),
      'saved',
    );
    expect(await held(), fromC);
    expect(fromC, far);
  });

  test('text guard: the Swift extension marks only the opened locked text', () {
    final calls = File('ios/NotificationService/PushPeek.swift')
        .readAsLinesSync()
        .where((l) => l.contains('PeekStoreReader.save('))
        .toList();
    expect(calls, hasLength(2));
    expect(calls[0], contains('? .group : .privateChat'));
    expect(calls[1], contains('mark: .none'));
  });
}

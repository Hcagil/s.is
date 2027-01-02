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
  late String lockTool;
  late StoreHarness h;
  late String key;
  final opened = <DriftMessageStore>[];

  setUpAll(() async {
    final so = await buildPeekLib();
    final lib = DynamicLibrary.open(so);
    save = lib.lookupFunction<_SaveC, _Save>('sis_peek_save_private');
    plain = lib.lookupFunction<_SaveC, _Save>('sis_peek_save');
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
    String conv = 'c9',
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

  Future<int?> held([String c = 'c9']) async {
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
        id: 'g1',
        title: 'Hikers',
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

  test(
    'private save for an unknown chat: 3, no row, far-future mark',
    () async {
      expect(write(), 3);
      expect(rawRows(), isEmpty);
      expect(await held(), far);
    },
  );

  test('a server time already kept is never moved', () async {
    final s = open();
    await DriftSecurityCodeStore(
      store: s,
      sessions: OlmKeyEngine(),
      pickleKey: _PickleKey(),
    ).markHeld('c9', at(5));
    await s.close();
    expect(write(t: 2), 3);
    expect(write(t: 9), 3);
    expect(await held(), us(5));
  });

  test('plain save for an unknown chat: 3, no row, no mark', () async {
    expect(write(fn: plain), 3);
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
  });

  test('busy (2): no mark', () async {
    final (p, _) = await otherProcessHolds(5000);
    final code = write();
    p.kill();
    await p.exitCode;
    expect(code, 2);
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
  });

  test('mark blocked: not saved, no row', () async {
    final db = raw();
    db.execute(
      "CREATE TRIGGER no_mark_i BEFORE INSERT ON meta WHEN new.key LIKE 'held:%' BEGIN SELECT RAISE(ABORT, 'no mark'); END",
    );
    db.execute(
      "CREATE TRIGGER no_mark_u BEFORE UPDATE ON meta WHEN new.key LIKE 'held:%' BEGIN SELECT RAISE(ABORT, 'no mark'); END",
    );
    db.close();
    expect(write(), isNot(0));
    expect(rawRows(), isEmpty);
    expect(await held(), isNull);
  });

  group('a chat with a row is written only when its partner is the sender', () {
    Future<void> appSaves(Conversation c) async {
      final app = open();
      await DriftChatListSnapshotStore(app).save('bob', [
        const Conversation(
          id: 'g1',
          title: 'Hikers',
          other: Member(userId: 'alice', displayName: 'Alice'),
        ),
        c,
      ]);
      await app.close();
    }

    test(
      'the row appears after the read, same sender: saved and marked',
      () async {
        final c9 = Conversation(
          id: 'c9',
          other: Member(userId: 'alice', displayName: 'Alice'),
        );
        await appSaves(c9);
        expect(write(), 0);
        final row = rawRows().single;
        expect(row['conversation_id'], 'c9');
        expect(row['sender_id'], 'alice');
        expect(row['body'], 'merhaba');
        expect(await held(), far);
      },
    );

    test('the row appears after the read, a group: nothing written', () async {
      final c9 = Conversation(id: 'c9', title: 'Club');
      await appSaves(c9);
      expect(write(), 3);
      expect(rawRows(), isEmpty);
      expect(await held(), isNull);
    });

    test(
      'the row appears after the read, another partner: nothing written',
      () async {
        final c9 = Conversation(
          id: 'c9',
          other: Member(userId: 'carol', displayName: 'Carol'),
        );
        await appSaves(c9);
        expect(write(), 3);
        expect(rawRows(), isEmpty);
        expect(await held(), isNull);
      },
    );

    test(
      'control: a known 1:1 chat of the sender gets its row and mark',
      () async {
        final c1 = Conversation(
          id: 'c1',
          other: Member(userId: 'alice', displayName: 'Alice'),
        );
        await appSaves(c1);
        expect(write(conv: 'c1'), 0);
        final row = rawRows().single;
        expect(row['conversation_id'], 'c1');
        expect(row['sender_id'], 'alice');
        expect(row['body'], 'merhaba');
        expect(await held('c1'), far);
      },
    );
  });
}

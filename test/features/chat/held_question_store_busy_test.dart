import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/opener_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;

class _SmallPickleKeyStore implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

/// The real code store; while [busy] another connection holds the file for
/// the length of each question.
class BusyMemory implements CipherChatMemory {
  BusyMemory(this._codes, this._lock);
  final DriftSecurityCodeStore _codes;
  final sql.Database Function() _lock;
  bool busy = false;
  int asked = 0;
  int _locks = 0;

  /// Ends the busy time and waits until no question still holds the file.
  Future<void> free() async {
    busy = false;
    await until(() async => _locks == 0);
  }

  Future<T> _gated<T>(Future<T> Function() call) async {
    if (!busy) return call();
    final raw = _lock();
    _locks++;
    try {
      return await call();
    } finally {
      raw.execute('ROLLBACK');
      _locks--;
      raw.close();
    }
  }

  @override
  Future<DateTime?> heldSince(String conversationId) {
    if (busy) asked++;
    return _gated(() => _codes.heldSince(conversationId));
  }

  @override
  Future<void> markHeld(String conversationId, DateTime at) =>
      _gated(() => _codes.markHeld(conversationId, at));
}

/// Looks again until [done]: a slow machine may be late, never wrong.
Future<void> until(Future<bool> Function() done) async {
  // Taken before the first await: it still names the line that waits.
  final from = StackTrace.current;
  final limit = DateTime.now().add(const Duration(seconds: 60));
  while (!await done()) {
    if (DateTime.now().isAfter(limit)) fail('waited 60 s, asked at:\n$from');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Message locked(String id, {int t = 0}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: lockedBodyPlaceholder,
  createdAt: at(t),
  ciphertext: ct(id),
  olmType: 1,
);

Message plain(String id, {int t = 0, String body = 'plain text'}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'bob',
  body: body,
  createdAt: at(t),
);

const timeout = Timeout(Duration(minutes: 2));

void main() {
  late ScriptEngine engine;
  late DriftMessageStore real;
  late DriftSecurityCodeStore codes;
  late BusyMemory memory;
  late StoreHarness h;
  late String key;

  sql.Database lock() {
    final raw = sql.sqlite3.open(h.file.path);
    raw.execute('PRAGMA key = "x\'$key\'";');
    raw.select('SELECT count(*) FROM sqlite_master');
    raw.execute('BEGIN EXCLUSIVE');
    return raw;
  }

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    real = h.open(owner: 'me', key: key);
    addTearDown(real.close);
    engine = ScriptEngine();
    codes = DriftSecurityCodeStore(
      store: real,
      sessions: OlmKeyEngine(),
      pickleKey: _SmallPickleKeyStore(),
    );
    memory = BusyMemory(codes, lock);
    // Create the store first: no phone meets a lock on a store that does not
    // exist yet, and creating one under a lock only tests the fake.
    await codes.heldSince('c1');
  });

  StoreMessageOpener make() {
    final o = StoreMessageOpener(
      me: () => 'me',
      engine: () => engine,
      store: () => real,
      peerKey: FakePeerKeys().call,
      memory: () => memory,
    );
    addTearDown(o.dispose);
    return o;
  }

  void opens(String id, String text) =>
      engine.answer[ct(id)] = () => Ok(encodeEnvelope(id: id, text: text));

  Future<void> hold() async {
    memory.busy = false;
    opens('l1', 'locked hello');
    await make().open([locked('l1', t: 5)]);
    final held = await codes.heldSince('c1');
    expect(held!.isAtSameMomentAs(at(5)), isTrue);
  }

  group('held question store busy', () {
    test(
      '1: held chat, busy=true, open plain late -> placeholder',
      timeout: timeout,
      () async {
        await hold();
        memory.busy = true;
        final res = await make().open([plain('late', t: 6, body: 'late')]);
        await real.upsertAll(res);
        expect(res.single.body, lockedBodyPlaceholder);
        expect(memory.asked, greaterThan(0));
        final stored = await real.newest('c1');
        expect(stored.any((m) => m.body == 'late'), isFalse);
      },
    );

    test(
      '2: same as 1 but after busy=false, open again -> still placeholder',
      timeout: timeout,
      () async {
        await hold();
        memory.busy = true;
        final first = await make().open([plain('late', t: 6, body: 'late')]);
        await real.upsertAll(first);
        await memory.free();
        final res = await make().open([plain('late', t: 6, body: 'late')]);
        await real.upsertAll(res);
        expect(res.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      '3: held chat, busy=true, fresh=true, backdated -> placeholder',
      timeout: timeout,
      () async {
        await hold();
        memory.busy = true;
        final res = await make().open([
          plain('f1', t: 1, body: 'backdated'),
        ], fresh: true);
        await real.upsertAll(res);
        expect(res.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      '4: never-held chat, busy=true, open old -> placeholder, then free -> plain',
      timeout: timeout,
      () async {
        memory.busy = true;
        final res1 = await make().open([plain('old', t: 1, body: 'hello')]);
        await real.upsertAll(res1);
        expect(res1.single.body, lockedBodyPlaceholder);
        await memory.free();
        final res2 = await make().open([plain('old', t: 1, body: 'hello')]);
        await real.upsertAll(res2);
        expect(res2.single.body, 'hello');
      },
    );

    test('5: never-held chat, busy=false -> plain', timeout: timeout, () async {
      final res = await make().open([plain('hello', t: 1, body: 'hello')]);
      await real.upsertAll(res);
      expect(res.single.body, 'hello');
    });

    test(
      '6: never-held chat, busy=true, lock then open locked + plain',
      timeout: timeout,
      () async {
        opens('l1', 'locked hello');
        memory.busy = true;
        final res = await make().open([locked('l1', t: 5)]);
        await real.upsertAll(res);
        final res2 = await make().open([
          locked('l1', t: 5),
          plain('late', t: 6, body: 'late'),
        ]);
        await real.upsertAll(res2);
        expect(res2[1].body, lockedBodyPlaceholder);
        await memory.free();
        final res3 = await make().open([
          locked('l1', t: 5),
          plain('late', t: 6, body: 'late'),
        ]);
        await real.upsertAll(res3);
        expect(res3[0].body, 'locked hello');
        expect(res3[1].body, lockedBodyPlaceholder);
        final held = await codes.heldSince('c1');
        expect(held, isNotNull);
        expect(held!.isAtSameMomentAs(at(5)), isTrue);
      },
    );

    test('7: markHeld while busy says it failed', timeout: timeout, () async {
      final raw = lock();
      try {
        await expectLater(
          codes.markHeld('c1', at(5)).timeout(const Duration(seconds: 40)),
          throwsA(isNot(isA<TimeoutException>())),
        );
      } finally {
        raw.execute('ROLLBACK');
        raw.close();
      }
      expect(await codes.heldSince('c1'), isNull);
    });

    test(
      '8: real store free: markHeld completes and heldSince matches',
      timeout: timeout,
      () async {
        await codes.markHeld('c1', at(5));
        final held = await codes.heldSince('c1');
        expect(held, isNotNull);
        expect(held!.isAtSameMomentAs(at(5)), isTrue);
      },
    );
  });
}

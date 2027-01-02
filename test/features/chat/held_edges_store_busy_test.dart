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
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/opener_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;
import 'held_question_store_busy_test.dart' hide main;
import 'held_sec_store_busy_test.dart' show NoSealed;

/// Only the write of the "private from now on" mark meets the busy store.
class MarkBusy implements CipherChatMemory {
  MarkBusy(this.codes, this.lock);
  final DriftSecurityCodeStore codes;
  final sql.Database Function() lock;
  @override
  Future<DateTime?> heldSince(String conversationId) =>
      codes.heldSince(conversationId);
  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    final raw = lock();
    try {
      await codes.markHeld(conversationId, at);
    } finally {
      raw.execute('ROLLBACK');
      raw.close();
    }
  }
}

/// A store whose reads fail for a reason that is not "busy".
class ReadsFail extends SlowStore {
  ReadsFail(super.real);
  Never _fail() => throw StateError('disk image is malformed');
  @override
  Future<Set<String>> messageIds(String conversationId) async => _fail();
  @override
  Future<List<Message>> newest(String conversationId, {int limit = 50}) async =>
      _fail();
  @override
  Future<List<Message>> older(
    String conversationId,
    DateTime before, {
    int limit = 50,
  }) async => _fail();
  @override
  Future<List<Message>> around(
    String conversationId,
    String messageId, {
    int each = 50,
  }) async => _fail();
  @override
  Future<StoredSync?> syncState(String conversationId) async => _fail();
}

class _Keys implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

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
      pickleKey: _Keys(),
    );
    memory = BusyMemory(codes, lock);
  });

  StoreMessageOpener make({
    MessageStore? Function()? store,
    CipherChatMemory? mem,
  }) {
    final o = StoreMessageOpener(
      me: () => 'me',
      engine: () => engine,
      store: store ?? () => real,
      peerKey: FakePeerKeys().call,
      memory: () => mem ?? memory,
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

  const timeout = Timeout(Duration(minutes: 2));

  group('held edges store busy', () {
    test(
      'the private mark could not be written: the next plain text stays shut',
      timeout: timeout,
      () async {
        final store = NoSealed(real);
        final o = make(mem: MarkBusy(codes, lock), store: () => store);
        opens('l1', 'locked hello');
        // Not saved to the store: saving the sealed row saves the mark with it.
        await o.open([locked('l1', t: 5)]);
        expect(
          await codes.heldSince('c1'),
          isNull,
          reason: 'setup: the mark did not reach the store',
        );
        final r = await o.open([plain('late', t: 6, body: 'late')]);
        expect(r.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      'the locked message of a busy moment opens afterwards',
      timeout: timeout,
      () async {
        opens('l1', 'locked hello');
        memory.busy = true;
        final o = make();
        await real.upsertAll(await o.open([locked('l1', t: 5)]));
        memory.busy = false;
        await Future<void>.delayed(const Duration(seconds: 5));
        final again = await o.open([locked('l1', t: 5)]);
        expect(again.single.body, 'locked hello');
        await real.upsertAll(again);
        expect((await real.newest('c1')).single.body, 'locked hello');
      },
    );

    test(
      'private chat, a history page while reads fail: shut',
      timeout: timeout,
      () async {
        await hold();
        final r = await make(store: () => ReadsFail(real))
            .open([plain('r1', t: 1, body: 'unproven')]);
        expect(r.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      'private chat, a live message while reads fail: shut',
      timeout: timeout,
      () async {
        await hold();
        final r = await make(store: () => ReadsFail(real))
            .open([plain('r2', t: 1, body: 'unproven')], fresh: true);
        expect(r.single.body, lockedBodyPlaceholder);
      },
    );
  });
}

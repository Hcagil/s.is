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
import '../../support/security_code_fakes.dart';
import '../../support/store_asked.dart';
import 'held_question_store_busy_test.dart' hide main;

class _Keys implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

/// A store whose reads fail for a reason that is not "busy".
class Flaky extends SlowStore implements RowRangeStore {
  Flaky(super.real);
  bool failing = true;
  final asks = <DateTime>[];

  void _gate() {
    if (failing) {
      asks.add(DateTime.now());
      throw StateError('disk image is malformed');
    }
  }

  @override
  Future<Set<String>> messageIds(String conversationId) async {
    _gate();
    return real.messageIds(conversationId);
  }

  @override
  Future<List<Message>> newest(String conversationId, {int limit = 50}) async {
    _gate();
    return real.newest(conversationId, limit: limit);
  }

  @override
  Future<List<Message>> older(
    String conversationId,
    DateTime before, {
    int limit = 50,
  }) async {
    _gate();
    return real.older(conversationId, before, limit: limit);
  }

  @override
  Future<List<Message>> around(
    String conversationId,
    String messageId, {
    int each = 50,
  }) async {
    _gate();
    return real.around(conversationId, messageId, each: each);
  }

  @override
  Future<StoredSync?> syncState(String conversationId) async {
    _gate();
    return real.syncState(conversationId);
  }

  @override
  Future<({Message? row, DateTime? from, DateTime? to})?> rowAndRange(
    String conversationId,
    String messageId,
  ) async {
    _gate();
    return (real as DriftMessageStore).rowAndRange(conversationId, messageId);
  }
}

void main() {
  late ScriptEngine engine;
  late DriftMessageStore real;
  late DriftSecurityCodeStore codes;
  late BusyMemory memory;
  late StoreHarness h;
  late String key;
  late String? who;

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
    who = 'me';
  });

  StoreMessageOpener make({
    MessageStore? Function()? store,
    CipherChatMemory? mem,
  }) {
    final o = StoreMessageOpener(
      me: () => who,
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

  group('held reads fail store busy', () {
    test(
      'a read that fails once: the rightful text is shown by itself',
      timeout: timeout,
      () async {
        await hold();
        final store = Flaky(real);
        final o = make(store: () => store);
        final seen = <Message>[];
        final sub = o.reopened.listen(seen.add);
        addTearDown(sub.cancel);
        final out = await o.open([
          plain('r1', t: 1, body: 'rightful'),
          plain('r2', t: 8, body: 'forged'),
        ]);
        expect(out[0].body, lockedBodyPlaceholder);
        expect(out[1].body, lockedBodyPlaceholder);
        await real.upsertAll(out);
        store.failing = false;
        await until(() async {
          final newest = await real.newest('c1');
          final r1 = newest.firstWhere((m) => m.id == 'r1');
          return seen.any((m) => m.body == 'rightful') && r1.body == 'rightful';
        });
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(seen.any((m) => m.body == 'forged'), isFalse);
        final stored = await real.newest('c1');
        expect(
          stored.firstWhere((m) => m.id == 'r2').body,
          lockedBodyPlaceholder,
        );
      },
    );

    test(
      'reads fail for good: stays shut and the asking gets rare',
      timeout: timeout,
      () async {
        await hold();
        final store = Flaky(real);
        final o = make(store: () => store);
        final out = await o.open([plain('r1', t: 1, body: 'rightful')]);
        expect(out.single.body, lockedBodyPlaceholder);
        await real.upsertAll(out);
        await Future<void>.delayed(const Duration(seconds: 45));
        final gaps = <int>[];
        for (var i = 1; i < store.asks.length; i++) {
          final diff = store.asks[i]
              .difference(store.asks[i - 1])
              .inMilliseconds;
          if (diff > 100) gaps.add(diff);
        }
        expect(gaps, isNotEmpty);
        expect(gaps.last, greaterThan(7000), reason: 'pauses grow: $gaps');
        expect(gaps.last, lessThan(70000));
        final stored = await real.newest('c1');
        expect(
          stored.firstWhere((m) => m.id == 'r1').body,
          lockedBodyPlaceholder,
        );
      },
    );

    test(
      'reads fail for good: nothing is asked after sign-out',
      timeout: timeout,
      () async {
        await hold();
        final store = Flaky(real);
        final o = make(store: () => store);
        final out = await o.open([plain('r1', t: 1, body: 'rightful')]);
        await real.upsertAll(out);
        await until(() async => store.asks.length >= 3);
        who = null;
        await Future<void>.delayed(const Duration(seconds: 3));
        final n = store.asks.length;
        await Future<void>.delayed(const Duration(seconds: 12));
        expect(store.asks.length, n);
      },
    );

    test(
      'a closed message store, private chat: shut, history and live',
      timeout: timeout,
      () async {
        final fake = FakeSecurityCodeStore()..held['c1'] = at(5);
        final o = make(mem: fake);
        await real.close();
        final history = await o.open([plain('r1', t: 1, body: 'unproven')]);
        final live = await o.open([
          plain('r2', t: 1, body: 'unproven'),
        ], fresh: true);
        expect(history.single.body, lockedBodyPlaceholder);
        expect(live.single.body, lockedBodyPlaceholder);
      },
    );

    test(
      'damaged message tables, real code store, private chat: shut, history and live',
      timeout: timeout,
      () async {
        await codes.markHeld('c1', at(5));
        await real.reconcilePage(
          'c1',
          [plain('p2', t: 2, body: 'kept')],
          asked: await real.heldIds('c1'),
          reachedStart: false,
        );
        expect(
          await real.syncState('c1'),
          isNotNull,
          reason: 'setup: state written',
        );
        final raw = lock();
        for (final r in raw.select(
          "SELECT name FROM sqlite_master WHERE type='table' AND (name LIKE '%messages%' OR name LIKE '%sync%')",
        )) {
          try {
            raw.execute(
              'ALTER TABLE "${r['name']}" RENAME TO "${r['name']}_gone"',
            );
          } catch (_) {}
        }
        raw.execute('COMMIT');
        raw.close();
        Object? state;
        try {
          state = await real.syncState('c1');
        } catch (_) {}
        expect(state, isNull, reason: 'setup: the read no longer works');
        expect(
          await codes.heldSince('c1'),
          isNotNull,
          reason: 'setup: the code store still reads',
        );
        final o = make();
        final history = await o.open([plain('r1', t: 1, body: 'unproven')]);
        final live = await o.open([
          plain('r2', t: 1, body: 'unproven'),
        ], fresh: true);
        expect(history.single.body, lockedBodyPlaceholder);
        expect(live.single.body, lockedBodyPlaceholder);
      },
    );
  });
}

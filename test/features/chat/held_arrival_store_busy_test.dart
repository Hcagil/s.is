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
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/opener_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;
import 'held_question_store_busy_test.dart' hide main;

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

  Future<void> privateChat() async {
    await real.reconcilePage(
      'c1',
      [plain('p2', t: 2, body: 'kept')],
      asked: await real.messageIds('c1'),
      reachedStart: false,
    );
    await hold();
    // The page that brought the locked one: the phone holds all of t2 to t5.
    await real.reconcilePage(
      'c1',
      [
        plain('p2', t: 2, body: 'kept'),
        plain('l1', t: 5, body: 'locked hello'),
      ],
      asked: await real.messageIds('c1'),
      reachedStart: false,
    );
  }

  Future<void> ordinaryChat() async => real.reconcilePage(
    'c1',
    [plain('p2', t: 2, body: 'kept')],
    asked: <String>{},
    reachedStart: false,
  );

  Future<void> arriveBusy(
    StoreMessageOpener o,
    Message row, {
    bool fresh = false,
  }) async {
    memory.busy = true;
    final out = await o.open([row], fresh: fresh);
    expect(
      out.single.body,
      lockedBodyPlaceholder,
      reason: 'setup: shut while busy',
    );
    if (fresh) {
      await real.upsertAll(out);
    } else {
      await real.extendOlder('c1', out, reachedStart: false);
    }
  }

  Future<void> restart(StoreMessageOpener o) async {
    o.dispose();
    await real.close();
    real = h.open(owner: 'me', key: key);
    addTearDown(real.close);
    codes = DriftSecurityCodeStore(
      store: real,
      sessions: OlmKeyEngine(),
      pickleKey: _Keys(),
    );
    memory = BusyMemory(codes, lock);
  }

  Future<String> body(String id) async =>
      (await real.newest('c1')).firstWhere((m) => m.id == id).body;

  Future<void> settle() => Future<void>.delayed(const Duration(seconds: 5));

  List<Message> listen(StoreMessageOpener o) {
    final seen = <Message>[];
    final sub = o.reopened.listen(seen.add);
    addTearDown(sub.cancel);
    return seen;
  }

  const timeout = Timeout(Duration(minutes: 2));

  void note(String id, String? value) {
    final raw = sql.sqlite3.open(h.file.path);
    raw.execute('PRAGMA key = "x\'$key\'";');
    // The note is kept under "sh" in the row's extra column.
    raw.execute('UPDATE messages SET extra = ? WHERE id = ?', [
      value == null ? null : '{"sh":"$value"}',
      id,
    ]);
    raw.close();
  }

  group('the note of a waiting row', () {
    test('b: restart, note present: shown', timeout: timeout, () async {
      await privateChat();
      final o = make();
      final row = plain('old', t: 1, body: 'older');
      await arriveBusy(o, row);
      await restart(o);
      expect((await make().open([row])).single.body, 'older');
    });

    for (final value in <String?>[null, 'garbled']) {
      test(
        'c: private chat, note $value: shut for good',
        timeout: timeout,
        () async {
          await privateChat();
          final o = make();
          final row = plain('old', t: 1, body: 'older');
          await arriveBusy(o, row);
          o.dispose();
          note('old', value);
          await restart(o);
          final again = make();
          final r = await again.open([row]);
          expect(r.single.body, lockedBodyPlaceholder);
          await real.upsertAll(r);
          expect((await again.open([row])).single.body, lockedBodyPlaceholder);
          expect(await body('old'), lockedBodyPlaceholder);
        },
      );

      test('c: ordinary chat, note $value: shown', timeout: timeout, () async {
        await ordinaryChat();
        final o = make();
        final row = plain('old', t: 1, body: 'hello');
        await arriveBusy(o, row);
        o.dispose();
        note('old', value);
        await restart(o);
        expect((await make().open([row])).single.body, 'hello');
      });
    }

    test(
      'a deletion arrives before the text was stored',
      timeout: timeout,
      () async {
        await ordinaryChat();
        final o = make();
        final seen = listen(o);
        memory.busy = true;
        await o.open([plain('d', t: 3, body: 'secret')], fresh: true);
        final gone = Message(
          id: 'd',
          conversationId: 'c1',
          senderId: 'bob',
          body: '',
          createdAt: at(3),
          deletion: MessageDeletion.placeholder,
        );
        await real.upsertAll(await o.open([gone], fresh: true));
        await memory.free();
        await settle();
        expect(seen.where((m) => m.body == 'secret'), isEmpty);
        final kept = (await real.newest('c1')).firstWhere((m) => m.id == 'd');
        expect(kept.deletion, MessageDeletion.placeholder);
        expect(kept.body, isNot('secret'));
      },
    );

    test(
      'rowAndRange answers null while the store is busy',
      timeout: timeout,
      () async {
        await ordinaryChat();
        expect(await real.rowAndRange('c1', 'p2'), isNotNull);
        final raw = lock();
        try {
          expect(await real.rowAndRange('c1', 'p2'), isNull);
        } finally {
          raw.execute('ROLLBACK');
          raw.close();
        }
      },
    );
  });

  group('held arrival store busy', () {
    test(
      'a: a false old date inside the held range stays shut for good',
      timeout: timeout,
      () async {
        await privateChat();
        final o = make();
        final seen = listen(o);
        final row = plain('f', t: 3, body: 'forged');
        await arriveBusy(o, row);
        memory.busy = false;
        await settle();
        expect(seen.where((m) => m.body == 'forged'), isEmpty);
        expect(await body('f'), lockedBodyPlaceholder);
        expect((await make().open([row])).single.body, lockedBodyPlaceholder);
        expect(
          (await make().open([row], fresh: true)).single.body,
          lockedBodyPlaceholder,
        );
      },
    );

    test(
      'a: the same with an app restart between busy and free',
      timeout: timeout,
      () async {
        await privateChat();
        final o = make();
        final row = plain('f', t: 3, body: 'forged');
        await arriveBusy(o, row);
        await restart(o);
        final r = await make().open([row]);
        await settle();
        expect(r.single.body, lockedBodyPlaceholder);
        expect(await body('f'), lockedBodyPlaceholder);
      },
    );

    test(
      'a: a backdated live message stays shut for good',
      timeout: timeout,
      () async {
        await privateChat();
        final o = make();
        final seen = listen(o);
        final row = plain('f', t: 1, body: 'forged');
        await arriveBusy(o, row, fresh: true);
        memory.busy = false;
        await settle();
        expect(seen.where((m) => m.body == 'forged'), isEmpty);
        expect(await body('f'), lockedBodyPlaceholder);
        expect((await make().open([row])).single.body, lockedBodyPlaceholder);
        expect(
          (await make().open([row], fresh: true)).single.body,
          lockedBodyPlaceholder,
        );
      },
    );

    test(
      'a: the backdated live message, app restarted between',
      timeout: timeout,
      () async {
        await privateChat();
        final o = make();
        final row = plain('f', t: 1, body: 'forged');
        await arriveBusy(o, row, fresh: true);
        await restart(o);
        final r = await make().open([row]);
        await settle();
        expect(r.single.body, lockedBodyPlaceholder);
        expect(await body('f'), lockedBodyPlaceholder);
      },
    );

    test(
      'b: an older text this phone did not hold yet is shown after the store is free',
      timeout: timeout,
      () async {
        await privateChat();
        final o = make();
        final seen = listen(o);
        final row = plain('old', t: 1, body: 'older');
        await arriveBusy(o, row);
        memory.busy = false;
        await settle();
        expect(await body('old'), 'older');
        expect(seen.map((m) => m.body), contains('older'));
        expect((await make().open([row])).single.body, 'older');
      },
    );

    test(
      'c: an ordinary chat shows its text after a restart between busy and free',
      timeout: timeout,
      () async {
        await ordinaryChat();
        final o = make();
        final row = plain('old', t: 1, body: 'hello');
        await arriveBusy(o, row);
        await restart(o);
        final r = await make().open([row]);
        await real.upsertAll(r);
        await settle();
        expect(r.single.body, 'hello');
        expect(await body('old'), 'hello');
      },
    );
  });
}

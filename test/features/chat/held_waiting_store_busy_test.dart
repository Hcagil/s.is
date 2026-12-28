import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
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
  late StoreHarness h2;
  late String key;
  late String key2;
  late DriftMessageStore other;
  late String? who;
  late DriftMessageStore current;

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
    await codes.heldSince('c1'); // the store exists before anything locks it

    // second store for another account
    h2 = await StoreHarness.create();
    key2 = await h2.newKey();
    other = h2.open(owner: 'other', key: key2);
    addTearDown(other.close);
  });

  StoreMessageOpener make() {
    final o = StoreMessageOpener(
      me: () => who,
      engine: () => engine,
      store: () => current,
      peerKey: FakePeerKeys().call,
      memory: () => memory,
    );
    addTearDown(o.dispose);
    return o;
  }

  Future<Message> arriveBusy(StoreMessageOpener o) async {
    memory.busy = true;
    final row = plain('p', t: 1, body: 'hello');
    final out = await o.open([row]);
    expect(
      out.single.body,
      lockedBodyPlaceholder,
      reason: 'setup: shut while busy',
    );
    await real.upsertAll(out);
    return row;
  }

  Future<Message> stored() async =>
      (await real.newest('c1')).firstWhere((m) => m.id == 'p');

  Future<void> settle() => Future<void>.delayed(const Duration(seconds: 5));

  List<Message> listen(StoreMessageOpener o) {
    final seen = <Message>[];
    final sub = o.reopened.listen(seen.add);
    addTearDown(sub.cancel);
    return seen;
  }

  setUp(() {
    who = 'me';
    current = real;
  });

  group('held waiting store busy', () {
    test(
      'by itself: the text appears on reopened and in the store',
      timeout: timeout,
      () async {
        final o = make();
        final seen = listen(o);
        await arriveBusy(o);
        await memory.free();
        await until(
          () async =>
              seen.any((m) => m.body == 'hello') &&
              (await stored()).body == 'hello',
        );
      },
    );

    test(
      'by itself with no chat open, then opened',
      timeout: timeout,
      () async {
        final o = make();
        await arriveBusy(o);
        await memory.free();
        await until(() async => (await stored()).body == 'hello');
        final kept = await stored();
        expect(kept.body, 'hello');
        expect((await make().open([kept])).single.body, 'hello');
      },
    );

    test(
      'account changed while waiting: nothing is written or shown',
      timeout: timeout,
      () async {
        final o = make();
        final seen = listen(o);
        await arriveBusy(o);
        who = 'other';
        current = other;
        o.reset();
        memory.busy = false;
        await settle();
        expect(seen, isEmpty);
        expect(await other.newest('c1'), isEmpty);
        expect((await stored()).body, lockedBodyPlaceholder);
      },
    );

    test('hidden while waiting stays gone', timeout: timeout, () async {
      final o = make();
      final seen = listen(o);
      await arriveBusy(o);
      o.forget('p');
      await real.remove('p');
      memory.busy = false;
      await settle();
      expect(seen, isEmpty);
      expect((await real.newest('c1')).where((m) => m.id == 'p'), isEmpty);
    });

    test(
      'deleted for everyone while waiting stays deleted',
      timeout: timeout,
      () async {
        final o = make();
        final seen = listen(o);
        await arriveBusy(o);
        final gone = Message(
          id: 'p',
          conversationId: 'c1',
          senderId: 'bob',
          body: '',
          createdAt: at(1),
          deletion: MessageDeletion.placeholder,
        );
        await real.upsertAll(await o.open([gone], fresh: true));
        memory.busy = false;
        await settle();
        final kept = await stored();
        expect(
          kept.deletion,
          MessageDeletion.placeholder,
          reason: 'store: still deleted',
        );
        expect(kept.body, isNot('hello'), reason: 'store: no text');
        expect(
          seen.where((m) => m.body == 'hello'),
          isEmpty,
          reason: 'screen: no text',
        );
      },
    );
  });
}

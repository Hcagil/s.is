import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';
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

/// The real code store; the write of the mark fails while [markFails]. With
/// [landing] set, a successful write waits there, and [lateRead] lets it land
/// while an older "never private" answer is still on its way to the app.
class FlakyMark implements CipherChatMemory {
  FlakyMark(this.codes);
  final DriftSecurityCodeStore codes;
  bool markFails = true;
  int marked = 0;
  Completer<void>? landing;
  bool writing = false;
  bool lateRead = false;
  bool raced = false;

  @override
  Future<DateTime?> heldSince(String conversationId) async {
    final answer = await codes.heldSince(conversationId);
    if (lateRead) {
      lateRead = false;
      raced = answer == null;
      landing!.complete();
      await until(() async => marked > 0);
    }
    return answer;
  }

  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    if (markFails) throw StateError('store busy');
    writing = true;
    await landing?.future;
    await codes.markHeld(conversationId, at);
    marked++;
  }
}

class BusyThenFlaky implements CipherChatMemory {
  BusyThenFlaky(this.busy, this.mark);
  final AlwaysBusy busy;
  final FlakyMark mark;
  final tries = <DateTime>[];
  @override
  Future<DateTime?> heldSince(String c) => busy.heldSince(c);
  @override
  Future<void> markHeld(String c, DateTime at) {
    tries.add(DateTime.now());
    return mark.markHeld(c, at);
  }
}

/// A store that stays busy; notes when it was asked.
class AlwaysBusy implements CipherChatMemory {
  AlwaysBusy(this.real);
  final BusyMemory real;
  final times = <DateTime>[];
  @override
  Future<DateTime?> heldSince(String conversationId) async {
    try {
      return await real.heldSince(conversationId);
    } finally {
      times.add(DateTime.now());
    }
  }

  @override
  Future<void> markHeld(String conversationId, DateTime at) =>
      real.markHeld(conversationId, at);
}

/// The real store; once [edit] is set, the edit is written right after the
/// app's next look at the row, before the app can write.
/// Saves every row but the sealed ones: saving one saves the mark with it.
class NoSealed extends EditAfterLook {
  NoSealed(super.real);
  @override
  Future<Set<String>> upsertAll(
    List<Message> messages, {
    DeleteStamp? askedAt,
  }) => super.upsertAll([
    for (final m in messages)
      if (m.sealed == null) m,
  ], askedAt: askedAt);
}

class EditAfterLook extends SlowStore implements RowRangeStore {
  EditAfterLook(super.real);
  Message? edit;
  bool edited = false;

  /// Runs inside the next look at a row, before the store is asked.
  Future<void> Function()? between;

  @override
  Future<({Message? row, DateTime? from, DateTime? to})?> rowAndRange(
    String conversationId,
    String messageId,
  ) async {
    final b = between;
    between = null;
    if (b != null) await b();
    final look = (real as DriftMessageStore).rowAndRange(
      conversationId,
      messageId,
    );
    final e = edit;
    if (e != null) {
      edit = null;
      edited = true;
      unawaited(real.upsertAll([e]));
    }
    return look;
  }
}

void main() {
  late ScriptEngine engine;
  late DriftMessageStore real;
  late DriftMessageStore other;
  late DriftSecurityCodeStore codes;
  late BusyMemory memory;
  late StoreHarness h;
  late StoreHarness h2;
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
    who = 'me';
    h = await StoreHarness.create();
    key = await h.newKey();
    real = h.open(owner: 'me', key: key);
    addTearDown(real.close);
    h2 = await StoreHarness.create();
    other = h2.open(owner: 'other', key: await h2.newKey());
    addTearDown(other.close);
    engine = ScriptEngine();
    codes = DriftSecurityCodeStore(
      store: real,
      sessions: OlmKeyEngine(),
      pickleKey: _Keys(),
    );
    memory = BusyMemory(codes, lock);
    await codes.heldSince('c1');
  });

  StoreMessageOpener make({
    CipherChatMemory Function()? mem,
    MessageStore Function()? store,
  }) {
    final o = StoreMessageOpener(
      me: () => who,
      engine: () => engine,
      store: store ?? () => who == 'me' ? real : other,
      peerKey: FakePeerKeys().call,
      memory: mem ?? () => memory,
    );
    addTearDown(o.dispose);
    return o;
  }

  void opens(String id, String text) =>
      engine.answer[ct(id)] = () => Ok(encodeEnvelope(id: id, text: text));

  List<Message> listen(StoreMessageOpener o) {
    final seen = <Message>[];
    final sub = o.reopened.listen(seen.add);
    addTearDown(sub.cancel);
    return seen;
  }

  Future<String> body(String id) async =>
      (await real.newest('c1')).firstWhere((m) => m.id == id).body;

  const timeout = Timeout(Duration(minutes: 3));

  test(
    'F1: the mark is written while a page is judged',
    timeout: timeout,
    () async {
      final mark = FlakyMark(codes);
      final store = NoSealed(real);
      final o = make(mem: () => mark, store: () => store);
      opens('l1', 'locked hello');
      // Not saved to the store: saving the sealed row saves the mark with it.
      await o.open([locked('l1', t: 5)]);
      expect(await codes.heldSince('c1'), isNull, reason: 'setup: not marked');
      mark.landing = Completer<void>();
      mark.markFails = false;
      await until(() async => mark.writing);
      mark.lateRead = true;
      final r = await o.open([
        plain('r1', t: 6, body: 'forged one'),
        plain('r3', t: 8, body: 'forged two'),
      ]);
      expect(mark.raced, isTrue, reason: 'setup: the answer was the old one');
      expect(r[0].body, lockedBodyPlaceholder, reason: 'row one');
      expect(r[1].body, lockedBodyPlaceholder, reason: 'row two');
    },
  );

  test(
    'F1: the mark is written between row 1 and row 2 of one page',
    timeout: timeout,
    () async {
      final mark = FlakyMark(codes);
      final store = NoSealed(real);
      final o = make(mem: () => mark, store: () => store);
      opens('l1', 'locked hello');
      // Not saved to the store: saving the sealed row saves the mark with it.
      await o.open([locked('l1', t: 5)]);
      expect(await codes.heldSince('c1'), isNull, reason: 'setup: not marked');
      mark.landing = Completer<void>();
      mark.markFails = false;
      await until(() async => mark.writing);
      store.between = () async {
        mark.landing!.complete();
        await until(() async => mark.marked > 0);
      };
      final r = await o.open([
        plain('old', t: 2, body: 'from before'),
        plain('late', t: 8, body: 'forged'),
      ]);
      expect(mark.marked, greaterThan(0), reason: 'setup: written mid page');
      expect(r[1].body, lockedBodyPlaceholder, reason: 'dated after the mark');
    },
  );

  test(
    'F4: a text waiting when the first locked one arrives stays shut',
    timeout: timeout,
    () async {
      final o = make();
      memory.busy = true;
      await real.upsertAll(
        await o.open([plain('p', t: 1, body: 'before')], fresh: true),
      );
      opens('l1', 'locked hello');
      await real.upsertAll(await o.open([locked('l1', t: 5)], fresh: true));
      await memory.free();
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(await body('p'), lockedBodyPlaceholder);
    },
  );

  test(
    'F4: forged texts dated before a delayed locked text stay shut',
    timeout: timeout,
    () async {
      final o = make();
      await codes.markHeld('c1', at(10));
      memory.busy = true;
      await real.upsertAll(
        await o.open([
          plain('f1', t: 1, body: 'forged one'),
          plain('f2', t: 2, body: 'forged two'),
          plain('f3', t: 3, body: 'forged three'),
        ], fresh: true),
      );
      opens('l0', 'delayed locked');
      await real.upsertAll(await o.open([locked('l0', t: 5)], fresh: true));
      await memory.free();
      await Future<void>.delayed(const Duration(seconds: 8));
      for (final id in ['f1', 'f2', 'f3']) {
        expect(await body(id), lockedBodyPlaceholder, reason: id);
      }
    },
  );
  test(
    'F6: a new mark that failed while the pauses are long is tried again quickly',
    timeout: timeout,
    () async {
      final mem = BusyThenFlaky(AlwaysBusy(memory), FlakyMark(codes));
      final o = make(mem: () => mem);
      memory.busy = true;
      await o.open([plain('w', t: 1, body: 'x')], fresh: true);
      await Future<void>.delayed(const Duration(seconds: 45));
      opens('l1', 'locked hello');
      await o.open([locked('l1', t: 5)], fresh: true);
      await until(() async => mem.tries.length >= 3);
      expect(
        mem.tries[2].difference(mem.tries[0]).inMilliseconds,
        lessThan(10000),
        reason: 'tries: ${mem.tries}',
      );
    },
  );
  test(
    'F7: a text edited while the waiting one is written stays edited',
    timeout: timeout,
    () async {
      final store = EditAfterLook(real);
      final o = make(store: () => store);
      memory.busy = true;
      await real.upsertAll(
        await o.open([plain('e', t: 1, body: 'old words')], fresh: true),
      );
      store.edit = Message(
        id: 'e',
        conversationId: 'c1',
        senderId: 'bob',
        body: 'new words',
        createdAt: at(1),
        editedAt: at(2),
      );
      await memory.free();
      await until(() async => store.edited);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(await body('e'), 'new words');
    },
  );

  test(
    'F8: another account signs in while a row waits in line',
    timeout: timeout,
    () async {
      final memoryB = FlakyMark(codes)..markFails = false;
      final asked = <String>[];
      final o = make(
        mem: () {
          if (who != 'me') asked.add(who!);
          return who == 'me' ? memory : memoryB;
        },
      );
      final seen = listen(o);
      final gate = Completer<void>();
      var decrypting = false;
      engine.during = (c) async {
        decrypting = true;
        await gate.future;
      };
      opens('l1', 'locked of A');
      final first = o.open([locked('l1', t: 5)]);
      await until(() async => decrypting);
      // Dated before the locked one: B's store, which never heard of a private
      // chat, would show it.
      final second = o.open([plain('a', t: 2, body: 'secret of A')]);
      who = 'other';
      gate.complete();
      await first;
      await second;
      await Future<void>.delayed(const Duration(seconds: 3));
      // B's store is made on first use: a file means A's row was judged with it.
      expect(h2.file.existsSync(), isFalse, reason: 'B\'s store was opened');
      expect(await other.newest('c1'), isEmpty, reason: 'nothing stored for B');
      expect(asked, isEmpty, reason: 'nothing judged under B');
      expect(seen.where((m) => m.body == 'secret of A'), isEmpty);
    },
  );

  test(
    'F6: a store busy for long is asked less and less often',
    timeout: timeout,
    () async {
      final mem = AlwaysBusy(memory);
      final o = make(mem: () => mem);
      memory.busy = true;
      await o.open([plain('w', t: 1, body: 'x')], fresh: true);
      await Future<void>.delayed(const Duration(seconds: 45));
      final gaps = [
        for (var i = 1; i < mem.times.length; i++)
          mem.times[i].difference(mem.times[i - 1]).inMilliseconds,
      ];
      expect(gaps, isNotEmpty);
      expect(gaps.last, greaterThan(7000), reason: 'pauses grow: $gaps');
      expect(gaps.last, lessThan(70000));
    },
  );

  test(
    'F6: nothing is asked any more after sign-out',
    timeout: timeout,
    () async {
      final mem = AlwaysBusy(memory);
      final o = make(mem: () => mem);
      memory.busy = true;
      await o.open([plain('w', t: 1, body: 'x')], fresh: true);
      await until(() async => mem.times.length >= 3);
      who = null;
      await Future<void>.delayed(const Duration(seconds: 3));
      final after = mem.times.length;
      await Future<void>.delayed(const Duration(seconds: 12));
      expect(mem.times.length, after);
    },
  );
}

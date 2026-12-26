// Group sessions of real phones: the compiled vodozemac library, real Olm
// accounts and real encrypted store files. What the server hands out is played
// by the test, true and false.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/data/drift_group_engine.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/key_engine.dart';
import 'package:sis/features/crypto/domain/session_engine.dart';

import '../../../support/key_directory_fakes.dart';
import '../../chat/data/store/store_harness.dart';

class _Phone {
  _Phone(this.id, this.store, this.groups, this.account);
  final String id;
  final DriftMessageStore store;
  final DriftGroupEngine groups;
  final KeyAccount account;

  static Future<_Phone> make(String id) async {
    final h = await StoreHarness.create();
    final store = h.open(owner: id, key: await h.newKey());
    addTearDown(store.close);
    final olm = OlmKeyEngine();
    final keys = FakePickleKeys();
    final account = await olm.create();
    await DriftOlmPickleStore(store)
        .save(account.pickle(await keys.loadOrCreate()));
    return _Phone(
      id,
      store,
      DriftGroupEngine(store: store, accounts: olm, pickleKey: keys),
      account,
    );
  }

  /// A new sending session for [chat], already handed to [to].
  Future<GroupSending> begin(String chat, [List<String> to = const []]) async {
    final s = _ok(await groups.start(chat, id));
    _ok(await groups.handedOut(s.sessionId, {for (final t in to) t: 'key-$t'}));
    return s;
  }

  Future<String> say(String chat, GroupSending s, String text) async =>
      _ok(await groups.lock(chat, s.sessionId, text)).ciphertext;

  Future<GroupKey> keyOf(String chat, GroupSending s, {String? from}) async =>
      GroupKey(
        sessionId: s.sessionId,
        conversationId: chat,
        senderId: id,
        signingKey: account.signingKey,
        signature: s.signature,
        key: _ok(await groups.keyFrom(s.sessionId, from))!,
      );
}

GroupKey _with(
  GroupKey k, {
  String? session,
  String? chat,
  String? sender,
  String? signing,
  String? signature,
  String? key,
}) => GroupKey(
  sessionId: session ?? k.sessionId,
  conversationId: chat ?? k.conversationId,
  senderId: sender ?? k.senderId,
  signingKey: signing ?? k.signingKey,
  signature: signature ?? k.signature,
  key: key ?? k.key,
);

T _ok<T>(Result<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final failure) => fail('$failure'),
};

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late _Phone ana, ben, eve;
  setUp(() async {
    ana = await _Phone.make('ana');
    ben = await _Phone.make('ben');
    eve = await _Phone.make('eve');
  });

  Future<Result<String>> open(
    _Phone who,
    String cipher, {
    String chat = 'g',
    String sender = 'ana',
    PlaintextSave? save,
  }) => who.groups.open(
    conversationId: chat,
    senderId: sender,
    ciphertext: cipher,
    save: save,
  );

  test('who has the key reads, as often as wanted and in any order', () async {
    final s = await ana.begin('g');
    final key = await ana.keyOf('g', s);
    final one = await ana.say('g', s, 'one');
    final two = await ana.say('g', s, 'two');
    expect(
      ((await open(ben, one)) as Err<String>).failure,
      isA<SessionPendingFailure>(),
    );
    _ok(await ben.groups.keep(key));
    expect(_ok(await open(ben, two)), 'two');
    expect(_ok(await open(ben, one)), 'one');
    expect(_ok(await open(ben, one)), 'one');
    expect(_ok(await ana.groups.sending('g'))!.sent, 2);
  });

  test('a session is not used before it was handed out', () async {
    final s = _ok(await ana.groups.start('g', 'ana'));
    expect(s.announced, isFalse);
    expect(
      await ana.groups.lock('g', s.sessionId, 'x'),
      isA<Err<LockedText>>(),
    );
    _ok(await ana.groups.handedOut(s.sessionId, {'ben': 'k'}));
    _ok(await ana.groups.lock('g', s.sessionId, 'x'));
    expect(await ana.groups.handedTo(s.sessionId), {'ben': 'k'});
  });

  test('a key handed out later opens nothing said before', () async {
    final s = await ana.begin('g');
    final before = await ana.say('g', s, 'before');
    final late = await ana.keyOf('g', s);
    final after = await ana.say('g', s, 'after');
    _ok(await ben.groups.keep(late));
    expect(_ok(await open(ben, after)), 'after');
    expect(await open(ben, before), isA<Err<String>>());

    // The maker may hand the older ones on, from a message that is real.
    final older = await ana.keyOf('g', s, from: before);
    _ok(await ben.groups.keep(older));
    expect(_ok(await open(ben, before)), 'before');
    // And a later copy never takes that away again.
    _ok(await ben.groups.keep(late));
    expect(_ok(await open(ben, before)), 'before');
  });

  test('no earlier start for a made-up message', () async {
    final s = await ana.begin('g');
    final m = await ana.say('g', s, 'one');
    final forged = '${m.substring(0, m.length - 8)}AAAAAAA=';
    expect(_ok(await ana.groups.keyFrom(s.sessionId, forged)), isNull);
    final other = await ana.begin('h');
    expect(_ok(await ana.groups.keyFrom(other.sessionId, m)), isNull);
  });

  test('a key only counts with the maker\'s own signature', () async {
    final s = await ana.begin('g');
    final key = await ana.keyOf('g', s);
    final mine = await eve.begin('g');
    final hers = await eve.keyOf('g', mine);
    for (final bad in [
      _with(key, chat: 'h'),
      _with(key, sender: 'eve'),
      _with(key, signing: eve.account.signingKey),
      _with(key, signature: mine.signature),
      _with(key, session: mine.sessionId),
      _with(key, key: hers.key),
      // Eve's own session under ana's name.
      _with(hers, sender: 'ana'),
      _with(hers, sender: 'ana', signing: key.signingKey),
      _with(key, key: 'AAAA'),
    ]) {
      expect(await ben.groups.keep(bad), isA<Err<void>>());
    }
    expect(await ben.groups.makerOf(key.sessionId), isNull);
    expect(await ben.groups.makerOf(mine.sessionId), isNull);
  });

  test('a message opens only for its own chat and sender', () async {
    final s = await ana.begin('g');
    _ok(await ben.groups.keep(await ana.keyOf('g', s)));
    final m = await ana.say('g', s, 'hello');
    expect(await open(ben, m, chat: 'h'), isA<Err<String>>());
    expect(await open(ben, m, sender: 'eve'), isA<Err<String>>());
    final cut = m.substring(0, m.length - 4);
    final swapped = m.replaceRange(60, 61, m[60] == 'A' ? 'B' : 'A');
    for (final bad in [cut, swapped, m.split(':').last, ':', '']) {
      expect(await open(ben, bad), isA<Err<String>>());
    }
    expect(_ok(await open(ben, m)), 'hello');
  });

  test('nothing is told as opened when it could not be saved', () async {
    final s = await ana.begin('g');
    _ok(await ben.groups.keep(await ana.keyOf('g', s)));
    final m = await ana.say('g', s, 'hello');
    final r = await open(
      ben,
      m,
      save: PlaintextSave.write((_) => throw StateError('disk')),
    );
    expect(r, isA<Err<String>>());
    expect(_ok(await open(ben, m)), 'hello');
  });

  test('a new session replaces the old for sending, not for reading', () async {
    final s = await ana.begin('g');
    final first = await ana.say('g', s, 'first');
    final next = await ana.begin('g');
    expect(next.sessionId, isNot(s.sessionId));
    expect(
      await ana.groups.lock('g', s.sessionId, 'x'),
      isA<Err<LockedText>>(),
    );
    _ok(await ben.groups.keep(await ana.keyOf('g', s, from: first)));
    expect(_ok(await open(ben, first)), 'first');
  });
}

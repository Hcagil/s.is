// t_93dcd3767e: a private chat does not trust a backdated plain message.
// In a chat that already held a locked text, a plain text from the peer
// shows locked when it is: new to this phone on a fresh path (live insert,
// change feed), whatever its date; stored only as the locked placeholder, on
// every path; or not stored and dated inside the range this phone already
// holds (syncState.contiguousFrom), on a history path. Every locked row seen
// marks the chat held (decrypted or not, own rows too). Written from the
// contract, never from the implementation; qa fakes, the REAL encrypted store.
// The range cases live in message_opener_range_test.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;
import '../../support/store_asked.dart';

Message locked(String id, {int t = 0, String sender = 'bob'}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: sender,
  body: lockedBodyPlaceholder,
  createdAt: at(t),
  ciphertext: ct(id),
  olmType: 1,
);

Message plain(
  String id, {
  int t = 0,
  String sender = 'bob',
  String body = 'plain text',
  bool poll = false,
  bool contact = false,
  SharedLocation? location,
  String? stickerId,
  bool albumCard = false,
  String? albumId,
  String? attachmentPath,
  Map<String, dynamic>? adminMsg,
}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: sender,
  body: body,
  createdAt: at(t),
  poll: poll,
  contact: contact,
  location: location,
  stickerId: stickerId,
  albumCard: albumCard,
  albumId: albumId,
  attachmentPath: attachmentPath,
  adminMsg: adminMsg,
);

void main() {
  late ScriptEngine engine;
  late DriftMessageStore real;
  late FakeSecurityCodeStore memory;

  setUp(() async {
    final h = await StoreHarness.create();
    real = h.open(owner: 'me', key: await h.newKey());
    addTearDown(real.close);
    engine = ScriptEngine();
    memory = FakeSecurityCodeStore();
  });

  StoreMessageOpener make({
    MessageStore? Function()? store,
    FakeSecurityCodeStore? mem,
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

  /// Holds chat c1 from t5 with a locked text that really opens.
  Future<void> hold() async {
    opens('l1', 'locked hello');
    await make().open([locked('l1', t: 5)]);
    expect(memory.held['c1'], at(5));
  }

  group('1-2 fresh path', () {
    test('1: a new backdated plain row on a fresh path shows locked', () async {
      await hold();
      final res = await make().open([
        plain('f1', t: 1, body: 'forged'),
      ], fresh: true);
      expect(res.single.body, lockedBodyPlaceholder);
    });

    test('2: a row stored with a readable body stays plain (fresh)', () async {
      await hold();
      await real.upsertAll([plain('s1', t: 1, body: 'old plain')]);
      final res = await make().open([
        plain('s1', t: 1, body: 'old plain'),
      ], fresh: true);
      expect(res.single.body, 'old plain');
    });

    test('2b: a stored readable row inside the held range stays plain on a '
        'history path', () async {
      await real.reconcilePage(
        'c1',
        [plain('s2', t: 2, body: 'kept')],
        asked: await real.heldIds('c1'),
        reachedStart: false,
      );
      await hold();
      final res = await make().open([plain('s2', t: 2, body: 'kept')]);
      expect(res.single.body, 'kept');
    });

    test('control: the date rule still locks a plain row after held', () async {
      await hold();
      final res = await make().open([plain('late', t: 6, body: 'late')]);
      expect(res.single.body, lockedBodyPlaceholder);
    });
  });

  group('4 history path outside the range (accepted limit)', () {
    test('syncState with contiguousFrom null: date rule only', () async {
      await hold();
      final store = _Sync(real, const StoredSync());
      final res = await make(store: () => store)
          .open([plain('n1', t: 3, body: 'old')]);
      expect(res.single.body, 'old');
      expect(store.asked, isTrue, reason: 'the opener read the sync state');
    });
  });

  group('5 a stored placeholder copy is never trusted', () {
    for (final fresh in [true, false]) {
      test(
        'stored placeholder, plain re-delivered, fresh=$fresh -> locked',
        () async {
          await hold();
          await real.upsertAll([
            Message(
              id: 'g1',
              conversationId: 'c1',
              senderId: 'bob',
              body: lockedBodyPlaceholder,
              createdAt: at(1),
            ),
          ]);
          final res = await make().open([
            plain('g1', t: 1, body: 'forged'),
          ], fresh: fresh);
          expect(res.single.body, lockedBodyPlaceholder);
        },
      );
    }

    test('the guard output written as production writes it, then the 5 s '
        'overlap re-read and the next first-page read: still locked', () async {
      await hold();
      final o = make();
      // Live insert: the guard locks it, the sync writes the output.
      final live = await o.open([
        plain('g2', t: 1, body: 'forged'),
      ], fresh: true);
      expect(live.single.body, lockedBodyPlaceholder);
      await real.upsertAll(live);
      // Overlap re-read of the change feed (fresh again).
      final overlap = await o.open([
        plain('g2', t: 1, body: 'forged'),
      ], fresh: true);
      expect(overlap.single.body, lockedBodyPlaceholder);
      await real.upsertAll(overlap);
      // Next chat open: the first page (not fresh), reconciled to the store.
      final page = await make().open([plain('g2', t: 1, body: 'forged')]);
      expect(page.single.body, lockedBodyPlaceholder);
      await real.reconcilePage(
        'c1',
        page,
        asked: await real.heldIds('c1'),
        reachedStart: false,
      );
      final stored = await real.newest('c1');
      expect(
        stored.firstWhere((m) => m.id == 'g2').body,
        lockedBodyPlaceholder,
      );
    });
  });

  group('6 store missing: date rule only; store failing: shut', () {
    test('store null', () async {
      memory.held['c1'] = at(5);
      final o = make(store: () => null);
      final before = await o.open([
        plain('n1', t: 1, body: 'no store'),
      ], fresh: true);
      expect(before.single.body, 'no store');
      final after = await o.open([
        plain('n2', t: 6, body: 'no store 2'),
      ], fresh: true);
      expect(after.single.body, lockedBodyPlaceholder);
    });

    test('every read throws (fresh)', () async {
      memory.held['c1'] = at(5);
      final o = make(store: () => _ReadThrows(real));
      final before = await o.open([
        plain('r1', t: 1, body: 'kept'),
      ], fresh: true);
      expect(before.single.body, lockedBodyPlaceholder, reason: 'reads fail');
      final after = await o.open([
        plain('r2', t: 6, body: 'late'),
      ], fresh: true);
      expect(after.single.body, lockedBodyPlaceholder);
    });

    test('syncState throws on a history path inside the range', () async {
      await real.reconcilePage(
        'c1',
        [plain('p2', t: 2, body: 'kept')],
        asked: await real.heldIds('c1'),
        reachedStart: false,
      );
      await hold();
      final res = await make(store: () => _ReadThrows(real))
          .open([plain('r3', t: 3, body: 'kept 3')]);
      expect(res.single.body, lockedBodyPlaceholder);
    });
  });

  group('7 every locked row seen marks the chat held', () {
    test('an unreadable peer row', () async {
      engine.answer[ct('u1')] = () => const Err(UnreadableMessageFailure());
      final res = await make().open([locked('u1', t: 4)]);
      expect(res.single.body, lockedBodyPlaceholder);
      expect(memory.held['c1'], at(4));
    });

    test('a peer row waiting for a session', () async {
      engine.answer[ct('w1')] = () => const Err(SessionPendingFailure());
      await make().open([locked('w1', t: 4)]);
      expect(memory.held['c1'], at(4));
    });

    test('an own row, with and without a stored copy', () async {
      await real.upsertAll([plain('o1', t: 3, sender: 'me', body: 'mine')]);
      final res = await make().open([locked('o1', t: 3, sender: 'me')]);
      expect(res.single.body, 'mine');
      expect(memory.held['c1'], at(3));
      final other = FakeSecurityCodeStore();
      await make(mem: other).open([locked('o2', t: 2, sender: 'me')]);
      expect(other.held['c1'], at(2));
      expect(engine.calls, isEmpty, reason: 'own rows are never decrypted');
    });

    test('a row answered from its stored copy (app restart)', () async {
      opens('l2', 'from disk');
      await make(mem: FakeSecurityCodeStore()).open([locked('l2', t: 4)]);
      final res = await make().open([locked('l2', t: 4)]);
      expect(res.single.body, 'from disk');
      expect(engine.calls, hasLength(1), reason: 'served from the store');
      expect(memory.held['c1'], at(4));
    });

    test('a fresh install that saw only an unreadable row still guards a '
        'later backdated plain row', () async {
      engine.answer[ct('u2')] = () => const Err(UnreadableMessageFailure());
      await make().open([locked('u2', t: 5)]);
      final res = await make().open([
        plain('b1', t: 1, body: 'backdated'),
      ], fresh: true);
      expect(res.single.body, lockedBodyPlaceholder);
    });

    test(
      'control: a fresh install with no locked row trusts history',
      () async {
        final res = await make().open([plain('b2', t: 1, body: 'backdated')]);
        expect(res.single.body, 'backdated');
        expect(memory.held['c1'], isNull);
      },
    );
  });

  group('8 excluded kinds are never flagged', () {
    final kinds = <String, Message>{
      'poll': plain('x-poll', t: 3, poll: true, body: 'Lunch?'),
      'contact': plain('x-contact', t: 3, contact: true, body: 'Ayla'),
      'location': plain(
        'x-loc',
        t: 3,
        body: 'Cafe',
        location: const SharedLocation(lat: 41.0, lng: 29.0, name: 'Cafe'),
      ),
      'sticker': plain('x-st', t: 3, stickerId: 'st1', body: 'sticker'),
      'album card': plain(
        'x-al',
        t: 3,
        albumCard: true,
        albumId: 'al1',
        body: 'Cats',
      ),
      'captioned media': plain(
        'x-cap',
        t: 3,
        attachmentPath: 'c1/a2.jpg',
        body: 'caption',
      ),
      'admin note': plain('x-adm', t: 3, adminMsg: {'k': 'hi'}, body: 'note'),
    };
    for (final fresh in [true, false]) {
      kinds.forEach((kind, msg) {
        test('$kind, fresh=$fresh, inside the held range', () async {
          await real.reconcilePage(
            'c1',
            [plain('p2', t: 2, body: 'kept')],
            asked: await real.heldIds('c1'),
            reachedStart: false,
          );
          await hold();
          final res = await make().open([msg], fresh: fresh);
          expect(res.single.body, msg.body);
          expect(res.single.stickerId, msg.stickerId);
        });
      });
    }
    test('words put in this member\'s own mouth look locked too', () async {
      await hold();
      final res = await make().open([
        plain('w1', t: 9, sender: 'me', body: 'never said'),
      ]);
      expect(res.single.body, lockedBodyPlaceholder);
    });

    test('what was said just before the first locked message shows', () async {
      engine.answer[ct('n2')] = () => Ok(encodeEnvelope(id: 'n2', text: 'now'));
      final both = await make().open([
        locked('n2', t: 5),
        plain('n1', t: 4, body: 'before'),
      ], fresh: true);
      expect([for (final m in both) m.body], ['now', 'before']);
    });

    test('and also when it comes after it, newer than what is held', () async {
      await real.reconcilePage(
        'c1',
        [plain('p2', t: 2, body: 'kept')],
        reachedStart: false,
        asked: const {},
      );
      await hold();
      final res = await make().open([
        plain('n1', t: 4, body: 'before'),
      ], fresh: true);
      expect(res.single.body, 'before');
    });

    test('and when the phone was away and reads the newest page first', () async {
      await real.reconcilePage(
        'c1',
        [plain('p2', t: 2, body: 'kept')],
        reachedStart: false,
        asked: const {},
      );
      await hold();
      // The page of the newest messages: from here on the phone holds up to t5.
      await real.reconcilePage(
        'c1',
        [locked('l1', t: 5)],
        reachedStart: false,
        asked: const {},
      );
      final o = make();
      Future<String> shown(String id, int t) async => (await o.open([
        plain(id, t: t, body: 'before'),
      ], fresh: true)).single.body;
      expect(await shown('n1', 4), 'before');
      // Not in what the phone had read already, and not after the locking.
      expect(await shown('n2', 1), lockedBodyPlaceholder);
      expect(await shown('n3', 6), lockedBodyPlaceholder);
    });

    test('but not once the phone holds that time without a gap', () async {
      await real.reconcilePage(
        'c1',
        [plain('p2', t: 2, body: 'kept')],
        reachedStart: false,
        asked: const {},
      );
      await hold();
      await real.reconcilePage(
        'c1',
        [plain('p2', t: 2, body: 'kept'), locked('l1', t: 5)],
        reachedStart: false,
        asked: const {},
      );
      for (final fresh in [true, false]) {
        final res = await make().open([
          plain('n$fresh', t: 4, body: 'late'),
        ], fresh: fresh);
        expect(res.single.body, lockedBodyPlaceholder, reason: '$fresh');
      }
    });

    test('a page after a mark without a time waits, and shows once the locked '
        'message gives the time', () async {
      await real.reconcilePage(
        'c1',
        [plain('p2', t: 2, body: 'kept')],
        reachedStart: false,
        asked: const {},
      );
      memory.held['c1'] = DateTime.utc(9999);
      final o = make();
      final told = <String>[];
      final sub = o.reopened.listen((m) => told.add('${m.id} ${m.body}'));
      addTearDown(sub.cancel);
      final early = plain('n1', t: 4, body: 'before');
      final late = plain('n2', t: 6, body: 'forged');
      for (final m in await o.open([early, late])) {
        expect(m.body, lockedBodyPlaceholder, reason: m.id);
      }
      memory.held['c1'] = at(5);
      memory.held[readUpToSlot('c1')] = at(2);
      final again = await o.open([early, late]);
      expect(
        [for (final m in again) m.body],
        ['before', lockedBodyPlaceholder],
      );
      await Future<void>.delayed(Duration.zero);
      expect(told, contains('n1 before'));
    });

    test('a private chat opens nothing of somebody who is not in it', () async {
      opens('b1', 'hi');
      opens('e1', 'I am bob too');
      final o = make();
      expect((await o.open([locked('b1', t: 1)])).single.body, 'hi');
      final before = engine.calls.length;
      final res = await o.open([locked('e1', t: 2, sender: 'eve')]);
      expect(res.single.body, lockedBodyPlaceholder);
      expect(engine.calls, hasLength(before));
    });

    test('a group made while the phone was off: what was said before the '
        'locking shows, also after its first locked message', () async {
      engine.answer[ct('g5')] = () => Ok(encodeEnvelope(id: 'g5', text: 'now'));
      final o = make();
      await o.open([locked('g5', t: 5)], fresh: true);
      await memory.markHeld(groupHeldSlot('c1'), at(5));
      Future<String> shown(String id, int t) async => (await o.open([
        plain(id, t: t, body: 'before'),
      ], fresh: true)).single.body;
      expect(await shown('n1', 2), 'before');
      expect(await shown('n2', 6), lockedBodyPlaceholder);
      // From now on the phone holds the chat from t3: nothing new gets in there.
      await real.reconcilePage(
        'c1',
        [plain('n3', t: 3, body: 'before'), locked('g5', t: 5)],
        reachedStart: false,
        asked: const {},
      );
      expect(await shown('n4', 4), lockedBodyPlaceholder);
      expect(await shown('n5', 1), 'before');
    });

    test(
      'once their app locks every kind, a readable one is not theirs',
      () async {
        final o = make();
        final now = DateTime.now();
        Message photo(String id, Duration after) => Message(
          id: id,
          conversationId: 'c1',
          senderId: 'bob',
          body: 'look',
          createdAt: now.add(after),
          attachmentPath: 'c1/$id.jpg',
        );
        engine.answer[ct('k1')] = () =>
            Ok(encodeEnvelope(id: 'k1', text: 'old'));
        await o.open([locked('k1', t: 1)]);
        const later = Duration(hours: 1);
        expect((await o.open([photo('a', later)])).single.body, 'look');
        engine.answer[ct('k2')] = () =>
            Ok(encodeEnvelope(id: 'k2', text: 'new', chat: 'c1'));
        await o.open([locked('k2', t: 2)]);
        final res = await o.open([photo('b', later), photo('c', -later)]);
        expect(res.first.body, lockedBodyPlaceholder);
        expect(res.first.attachmentPath, isNull);
        expect(res.last.body, 'look');
      },
    );

    test('an older version never takes the place of an edited one', () async {
      Message row(String cipher) => Message(
        id: 'e1',
        conversationId: 'c1',
        senderId: 'bob',
        body: lockedBodyPlaceholder,
        createdAt: at(3),
        ciphertext: ct(cipher),
        olmType: 1,
      );
      String said(String text, int edit) =>
          encodeContent('e1', LockedContent(text: text), edit: edit);
      engine.answer[ct('v0')] = () => Ok(said('first', 0));
      engine.answer[ct('v1')] = () => Ok(said('second', 1000));
      engine.answer[ct('v2')] = () => Ok(said('third', 2000));
      final o = make();
      Future<String> shown(StoreMessageOpener by, String v) async =>
          (await by.open([row(v)])).single.body;
      expect(await shown(o, 'v0'), 'first');
      expect(await shown(o, 'v1'), 'second');
      expect(await shown(o, 'v0'), 'second');
      expect(await shown(o, 'v2'), 'third');
      expect(await shown(o, 'v1'), 'third');
      // The same after a restart.
      for (final v in ['v0', 'v1', 'v2']) {
        expect(await shown(make(), v), 'third');
      }
    });

    test('opened once, a message is not shown in another chat', () async {
      engine.answer[ct('p1')] = () =>
          Ok(encodeEnvelope(id: 'p1', text: 'just us', chat: 'c1'));
      final o = make();
      final row = locked('p1', t: 3);
      expect((await o.open([row])).single.body, 'just us');
      final moved = Message(
        id: row.id,
        conversationId: 'c2',
        senderId: row.senderId,
        body: lockedBodyPlaceholder,
        createdAt: row.createdAt,
        ciphertext: row.ciphertext,
        olmType: row.olmType,
      );
      expect((await o.open([moved])).single.body, lockedBodyPlaceholder);
    });

    test('a locked group opens nothing locked for a private chat', () async {
      memory.held['c1'] = at(1);
      memory.held[groupHeldSlot('c1')] = at(1);
      opens('p1', 'said in private');
      final res = await make().open([locked('p1', t: 3)]);
      expect(res.single.body, lockedBodyPlaceholder);
      expect(engine.calls, isEmpty);
    });

    kinds.forEach((kind, msg) {
      final still = kind == 'admin note' || kind == 'own row';
      test('$kind in a locked group: ${still ? 'shown' : 'not'}', () async {
        final group = Message(
          id: 'g1',
          conversationId: 'c1',
          senderId: 'peer',
          body: lockedBodyPlaceholder,
          createdAt: at(1),
          ciphertext: '${'A' * 43}:QUJD',
          olmType: 2,
        );
        await make().open([group]);
        final res = await make().open([msg], fresh: true);
        final shown = res.single;
        expect(shown.body, still ? msg.body : lockedBodyPlaceholder);
        expect(shown.id, msg.id);
        if (!still) {
          expect(shown.hasAttachment, isFalse);
          expect(shown.location, isNull);
          expect(shown.stickerId, isNull);
        }
      });
    });
  });
}

/// The real store, but syncState answers [state] and records that it was read.
class _Sync extends SlowStore {
  _Sync(super.real, this.state);
  final StoredSync? state;
  bool asked = false;

  @override
  Future<StoredSync?> syncState(String conversationId) async {
    asked = true;
    return state;
  }
}

/// A store whose every read throws (a broken disk); writes pass through.
class _ReadThrows extends SlowStore {
  _ReadThrows(super.real);

  @override
  Future<List<Message>> newest(String conversationId, {int limit = 50}) =>
      throw StateError('read failed');
  @override
  Future<List<Message>> older(
    String conversationId,
    DateTime before, {
    int limit = 50,
  }) => throw StateError('read failed');
  @override
  Future<List<Message>> around(
    String conversationId,
    String messageId, {
    int each = 50,
  }) => throw StateError('read failed');
  @override
  Future<List<Message>> search(
    String query, {
    String? conversationId,
    int limit = 100,
  }) => throw StateError('read failed');
  @override
  Future<StoredSync?> syncState(String conversationId) =>
      throw StateError('read failed');
}

// The iPhone notification extension's C store reader (ios/NotificationService/
// PeekStore.c, sis_peek_read) against a REAL encrypted store file written by
// the production Dart store and REAL Olm sessions. Written from the header and
// the contract only, never from the implementation.
//
// The reader is compiled here with clang (the development image has it) and
// linked with SQLite3 Multiple Ciphers built from the same pinned amalgamation
// and flags as ios/NotificationService/build_native.sh, then called over FFI.
@TestOn('linux')
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart' show MessageDeletion;
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';

import 'package:sis/features/crypto/data/drift_group_engine.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/domain/group_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';

import '../../../support/key_directory_fakes.dart';
import '../../chat/data/store/store_harness.dart';
import '../../crypto/data/olm_peek_store_test.dart' show Phone, ok;
import 'peek_c_build.dart';

final class SisPeekRows extends Struct {
  external Pointer<Uint8> ownerId;
  external Pointer<Uint8> peerUserId;
  external Pointer<Uint8> peerName;
  external Pointer<Uint8> storedBody;
  external Pointer<Uint8> account;
  external Pointer<Uint8> keyElsewhere;
  @Int32()
  external int sessionCount;
  @Int32()
  external int hasChatRow;
  external Pointer<Pointer<Uint8>> sessionIds;
  external Pointer<Pointer<Uint8>> sessionPeerIds;
  external Pointer<Pointer<Uint8>> sessionIdentityKeys;
  external Pointer<Pointer<Uint8>> sessionPickles;
  external Pointer<Uint8> storedSender;
  external Pointer<Uint8> storedSpecial;
  external Pointer<Uint8> storedContent;
  external Pointer<Uint8> groupHeld;
  external Pointer<Uint8> groupChat;
}

typedef _ReadC = Int32 Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<SisPeekRows>,
);
typedef _Read = int Function(
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<SisPeekRows>,
);

typedef _GroupC = Int32 Function(
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Size,
  Pointer<Size>,
);
typedef _Group = int Function(
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  int,
  Pointer<Size>,
);

final class _Pickle implements PickleKeyStore {
  _Pickle(this.key);
  final List<int> key;
  @override
  Future<List<int>> loadOrCreate() async => key;
  @override
  Future<void> delete() async {}
}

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

String? _s(Pointer<Uint8> p) {
  if (p == nullptr) return null;
  var n = 0;
  while (p[n] != 0) {
    n++;
  }
  return utf8.decode(p.asTypedList(n));
}

/// What one sis_peek_read call returned, copied out before sis_peek_free.
class Rows {
  Rows(this.rc, SisPeekRows r)
    : ownerId = _s(r.ownerId),
      peerUserId = _s(r.peerUserId),
      peerName = _s(r.peerName),
      storedBody = _s(r.storedBody),
      account = _s(r.account),
      keyElsewhere = _s(r.keyElsewhere),
      storedSender = _s(r.storedSender),
      storedContent = _s(r.storedContent),
      groupHeld = _s(r.groupHeld),
      groupChat = _s(r.groupChat),
      storedSpecial = _s(r.storedSpecial),
      hasChatRow = r.hasChatRow,
      sessionPeers = [
        for (var i = 0; i < r.sessionCount; i++) _s(r.sessionPeerIds[i]),
      ],
      sessionKeys = [
        for (var i = 0; i < r.sessionCount; i++) _s(r.sessionIdentityKeys[i]),
      ];
  final int rc;
  final String? ownerId, peerUserId, peerName, storedBody, account;
  final String? keyElsewhere, storedSender, storedSpecial;
  final String? storedContent, groupHeld, groupChat;
  final int hasChatRow;
  final List<String?> sessionPeers, sessionKeys;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late _Read read;
  late void Function(Pointer<SisPeekRows>) free;
  late Phone alice;
  late Phone bob;
  late Phone carol;

  setUpAll(() async {
    final so = await buildPeekLib();
    final lib = DynamicLibrary.open(so);
    read = lib.lookupFunction<_ReadC, _Read>('sis_peek_read');
    free = lib
        .lookupFunction<
          Void Function(Pointer<SisPeekRows>),
          void Function(Pointer<SisPeekRows>)
        >('sis_peek_free');
    File(so).deleteSync();
  });

  /// Bob's phone: chats c1 (with alice) and c2 (with carol); one stored Olm
  /// session with alice (alice's real identity key), none with carol; m2 is
  /// a placeholder row in c1. The store is closed afterwards.
  setUp(() async {
    alice = await Phone.make('alice');
    bob = await Phone.make('bob');
    carol = await Phone.make('carol');
    await DriftChatListSnapshotStore(bob.store).save('bob', const [
      Conversation(
        id: 'c1',
        other: Member(userId: 'alice', displayName: 'Alice'),
      ),
      Conversation(
        id: 'c2',
        other: Member(userId: 'carol', displayName: 'Carol'),
      ),
      Conversation(id: 'g1', title: 'Club'),
    ]);
    ok(await alice.engine.createOutbound('bob', bob.keys()));
    final m1 = ok(
      await alice.engine.encrypt(
        'bob',
        encodeEnvelope(id: 'm1', text: 'first'),
        peerIdentityKey: bob.identityKey,
      ),
    );
    ok(
      await bob.engine.decrypt(
        peerUserId: 'alice',
        peerIdentityKey: alice.identityKey,
        ciphertext: m1.ciphertext,
        olmType: m1.olmType,
      ),
    );
    await bob.store.upsertAll([
      msg('m2', conv: 'c1', sender: 'alice', body: lockedBodyPlaceholder),
    ]);
    await bob.store.close();
  });

  Rows peek({
    String conv = 'c1',
    String id = 'm2',
    String? sk,
    String? si,
    String? key,
    String? group,
  }) {
    final args = [
      _c(bob.h.file.path),
      _c(key ?? bob.keyHex),
      _c(conv),
      _c(id),
      _c(sk),
      _c(si),
      _c(group),
    ];
    final out = _calloc(1, sizeOf<SisPeekRows>()).cast<SisPeekRows>();
    try {
      final rc = read(
        args[0],
        args[1],
        args[2],
        args[3],
        args[4],
        args[5],
        args[6],
        out,
      );
      final rows = Rows(rc, out.ref);
      free(out);
      return rows;
    } finally {
      _free(out.cast());
      for (final a in args) {
        if (a != nullptr) _free(a.cast());
      }
    }
  }

  test('the old fields are still read: owner, peer, placeholder, account and '
      "the peer's sessions with their identity keys", () {
    final r = peek();
    expect(r.rc, 0);
    expect(r.ownerId, 'bob');
    expect(r.peerUserId, 'alice');
    expect(r.storedBody, lockedBodyPlaceholder);
    expect(r.account, isNotNull);
    expect(r.sessionPeers, isNotEmpty);
    expect(r.sessionPeers, everyElement('alice'));
    expect(r.sessionKeys, everyElement(alice.identityKey));
    expect(r.keyElsewhere, isNull, reason: 'no sender key was given');
  });

  // Audit L3 (t_a9ef0f411f Fix 3): the notification name comes from the
  // phone's own copy of the chat (json other.name), not from the push.
  test("peer_name is the chat partner's name from the phone's own copy", () {
    expect(peek().peerName, 'Alice');
    expect(peek(conv: 'c2', id: 'none').peerName, 'Carol');
  });

  test('peer_name is NULL for a chat not in the copy', () {
    expect(peek(conv: 'c9', id: 'none').peerName, isNull);
  });

  test('group_chat: a chat the phone knows without one other member, or one '
      'locked as a group', () async {
    expect(peek().groupChat, isNull);
    expect(peek(conv: 'c9', id: 'none').groupChat, isNull);
    bob.reopen();
    await DriftChatListSnapshotStore(bob.store)
        .save('bob', const [Conversation(id: 'g1', title: 'Family')]);
    await DriftSecurityCodeStore(
      store: bob.store,
      sessions: bob.olm,
      pickleKey: FakePickleKeys(),
    ).markHeld(groupHeldSlot('g2'), DateTime.utc(2026, 1, 2));
    await bob.store.close();
    expect(peek(conv: 'g1', id: 'none').groupChat, '1');
    expect(peek(conv: 'g2', id: 'none').groupChat, '1');
  });

  test('a wrong store key is "not readable" (1)', () {
    expect(peek(key: 'ab' * 32).rc, 1);
  });

  // t_5d6bdca09e: stored_sender is messages.sender_id of the stored_body row.
  group('stored_sender', () {
    test("is the row's sender, NULL when there is no row", () {
      expect(peek().storedSender, 'alice');
      expect(peek(id: 'none').storedSender, isNull);
      expect(peek(conv: 'c2').storedSender, isNull, reason: 'm2 is in c1');
    });

    test('is my own id for a row I sent, and NULL for a deleted row', () async {
      bob.reopen();
      await bob.store.upsertAll([
        msg('m7', conv: 'c1', sender: 'bob', body: 'mine'),
        msg(
          'm6',
          conv: 'c1',
          sender: 'alice',
          body: 'gone',
          deletion: MessageDeletion.placeholder,
        ),
      ]);
      await bob.store.close();
      final mine = peek(id: 'm7');
      expect(mine.storedBody, 'mine');
      expect(mine.storedSender, 'bob');
      final gone = peek(id: 'm6');
      expect(gone.storedBody, isNull);
      expect(gone.storedSender, isNull);
    });
  });

  // A stored row that is not a text comes back in the shape of its envelope, so the Rust notice functions word it like a pushed one.
  group('stored_content', () {
    const id = '33333333-3333-4333-8333-333333333333';
    final vectors = (jsonDecode(
      File('test/fixtures/locked_notice_vectors.json').readAsStringSync(),
    ) as List).cast<Map<String, dynamic>>();

    test('is NULL for a text and for no row', () {
      expect(peek().storedContent, isNull);
      expect(peek(id: 'none').storedContent, isNull);
    });

    for (final v in vectors) {
      test('of a stored row: ${v['name']}', () async {
        final content = decodeEnvelope(jsonEncode(v['envelope']), id)!;
        bob.reopen();
        await bob.store.upsertAll([
          content.on(msg(id, conv: 'c1', sender: 'alice', body: '')),
        ]);
        await bob.store.close();
        final stored = peek(id: id).storedContent;
        if (!content.rich) {
          expect(stored, isNull);
          return;
        }
        final j = (jsonDecode(stored!) as Map<String, dynamic>)
          ..removeWhere((_, value) => value == null);
        final e = v['envelope'] as Map<String, dynamic>;
        expect(j['i'], id);
        expect(j['t'], e['t']);
        expect(j['k'], e['k']);
        expect(j['st'], e['st']);
        for (final kind in ['al', 'loc', 'c', 'p', 'f']) {
          expect(j.containsKey(kind), e.containsKey(kind), reason: kind);
        }
        if (e['f'] case final Map<String, dynamic> f) {
          final got = j['f'] as Map<String, dynamic>;
          expect((got['m'], got['n'], got['d']), (f['m'], f['n'], f['d']));
        }
      });
    }
  });

  // A group message: what the phone holds of its session, handed to the Rust entry the extension calls with it.
  test('group_held opens a group message through sis_peek_group, as its '
      "sender's only", () async {
    const id = '33333333-3333-4333-8333-333333333333';
    DriftGroupEngine groups(Phone p) => DriftGroupEngine(
      store: p.store,
      accounts: p.olm,
      pickleKey: _Pickle(p.pk),
    );
    bob.reopen();
    final from = groups(alice);
    final started = ok(await from.start('g', 'alice'));
    ok(await from.handedOut(started.sessionId, const {}));
    ok(
      await groups(bob).keep(
        GroupKey(
          sessionId: started.sessionId,
          conversationId: 'g',
          senderId: 'alice',
          signingKey: alice.keys().signingKey,
          signature: started.signature,
          key: ok(await from.keyFrom(started.sessionId, null))!,
        ),
      ),
    );
    final m = ok(
      await from.lock(
        'g',
        started.sessionId,
        encodeEnvelope(id: id, text: 'hello all'),
      ),
    );
    await bob.store.close();
    expect(peek(conv: 'g').groupHeld, isNull, reason: 'no session asked for');
    expect(peek(conv: 'g', group: 'another').groupHeld, isNull);
    final held = peek(conv: 'g', id: id, group: started.sessionId).groupHeld;
    expect(held, isNotNull);

    final open = DynamicLibrary.open('rust/target/release/librust_lib_sis.so')
        .lookupFunction<_GroupC, _Group>('sis_peek_group');
    (int, String) opened(String sender) {
      final key = _calloc(32, 1).cast<Uint8>();
      key.asTypedList(32).setAll(0, bob.pk);
      final args = [held, 'g', sender, id, null, m.ciphertext].map(_c).toList();
      final out = _calloc(4096, 1).cast<Uint8>();
      final len = _calloc(1, sizeOf<Size>()).cast<Size>();
      try {
        final [stored, chat, from, message, reactor, ct] = args;
        final code = open(
          key,
          32,
          stored,
          chat,
          from,
          message,
          reactor,
          ct,
          out,
          4096,
          len,
        );
        return (code, utf8.decode(out.asTypedList(len.value)));
      } finally {
        for (final p in [...args, key, out, len.cast<Uint8>()]) {
          if (p != nullptr) _free(p.cast());
        }
      }
    }

    expect(opened('alice'), (0, 'hello all'));
    expect(opened('carol'), (4, ''));
  });

  group('key_elsewhere', () {
    test("is set when the sender key is a stored session's key of ANOTHER "
        'user than the sender id', () {
      final r = peek(conv: 'c2', sk: alice.identityKey, si: 'carol');
      expect(r.rc, 0);
      expect(r.keyElsewhere, isNotNull);
    });

    test('is set whatever chat the push names (the check is store-wide)', () {
      // c1's own peer is alice; the claimed sender carol uses alice's key.
      expect(peek(sk: alice.identityKey, si: 'carol').keyElsewhere, isNotNull);
      // A chat that is not in the snapshot at all.
      expect(
        peek(
          conv: 'c9',
          id: 'mx',
          sk: alice.identityKey,
          si: 'carol',
        ).keyElsewhere,
        isNotNull,
      );
    });

    test('is NULL when the stored session with that key belongs to the '
        'sender itself (key matches, user is the same)', () {
      final r = peek(sk: alice.identityKey, si: 'alice');
      expect(r.rc, 0);
      expect(r.keyElsewhere, isNull);
    });

    test('is NULL when no stored session has that key (user differs, key '
        'does not match)', () {
      // carol's real key: well-formed, but no session of Bob's holds it.
      final r = peek(conv: 'c2', sk: carol.identityKey, si: 'carol');
      expect(r.rc, 0);
      expect(r.keyElsewhere, isNull);
      expect(
        peek(conv: 'c2', sk: carol.identityKey, si: 'dave').keyElsewhere,
        isNull,
      );
    });

    test('is NULL without a sender key', () {
      expect(peek(conv: 'c2', si: 'carol').keyElsewhere, isNull);
      expect(peek(conv: 'c2', sk: '', si: 'carol').keyElsewhere, isNull);
    });
  });

  group('whose sessions are read', () {
    test("a chat with a known peer reads that peer's sessions, never the "
        "sender id's", () {
      final r = peek(conv: 'c2', si: 'alice', sk: alice.identityKey);
      expect(r.rc, 0);
      expect(r.peerUserId, 'carol');
      expect(r.sessionPeers, isEmpty, reason: 'carol has no session');
      final r1 = peek(si: 'carol');
      expect(r1.peerUserId, 'alice');
      expect(r1.sessionPeers, isNotEmpty);
      expect(r1.sessionPeers, everyElement('alice'));
    });

    test('a chat with no known peer reads the sender id\'s sessions', () {
      final r = peek(conv: 'c9', id: 'mx', si: 'alice');
      expect(r.rc, 0);
      expect(r.peerUserId, isNull);
      expect(r.storedBody, isNull);
      expect(r.sessionPeers, isNotEmpty);
      expect(r.sessionPeers, everyElement('alice'));
      expect(r.sessionKeys, everyElement(alice.identityKey));
    });

    test('a chat with no known peer and no sender id reads no sessions', () {
      final r = peek(conv: 'c9', id: 'mx');
      expect(r.rc, 0);
      expect(r.peerUserId, isNull);
      expect(r.sessionPeers, isEmpty);
    });
  });

  group('has_chat_row', () {
    test('chat not in store', () {
      final r = peek(conv: 'c9', id: 'none');
      expect(r.rc, 0);
      expect(r.hasChatRow, 0);
    });

    test('group row', () {
      final r = peek(conv: 'g1', id: 'none');
      expect(r.rc, 0);
      expect(r.hasChatRow, 1);
      expect(r.peerUserId, isNull);
    });

    test('chat with partner', () {
      final r = peek(conv: 'c1');
      expect(r.rc, 0);
      expect(r.hasChatRow, 1);
      expect(r.peerUserId, 'alice');
    });

    test('deleted chat', () async {
      final r1 = peek(conv: 'c2', id: 'none');
      expect(r1.hasChatRow, 1);
      bob.reopen();
      await bob.store.deleteConversation('c2');
      await bob.store.close();
      final r2 = peek(conv: 'c2', id: 'none');
      expect(r2.hasChatRow, 0);
      expect(r2.rc, 0);
    });
  });

  test('the store file is byte-for-byte unchanged and no journal is left '
      'after every kind of read', () async {
    final before = await bob.h.file.readAsBytes();
    final mtime = await bob.h.file.lastModified();
    final walBefore = bob.h.wal.existsSync()
        ? await bob.h.wal.readAsBytes()
        : null;

    peek();
    peek(conv: 'c2', sk: alice.identityKey, si: 'carol');
    peek(conv: 'c9', id: 'mx', si: 'alice');
    peek(key: 'ab' * 32);

    expect(await bob.h.file.readAsBytes(), before);
    expect(await bob.h.file.lastModified(), mtime);
    expect(
      bob.h.wal.existsSync() ? await bob.h.wal.readAsBytes() : null,
      walBefore,
    );
    // The app opens it as before.
    bob.reopen();
    expect(ids(await bob.store.newest('c1')), contains('m2'));
  });
}

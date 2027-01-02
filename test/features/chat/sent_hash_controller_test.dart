// The hash of what this phone sent (backup_sent), at the controller seam with a
// REAL on-phone store. Written from the contract, never from the implementation.
//
// Plain test(): the store does real file IO.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/encrypted_send_fakes.dart';
import '../../support/fakes.dart';
import '../../support/key_directory_fakes.dart';
import '../../support/memory_send_queue_store.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const bob = Member(userId: 'u2', displayName: 'Bob');
const offline = NetworkFailure('No connection', retryable: true);

ClaimedKeys keysOf(String identity, {String otk = ''}) => ClaimedKeys(
  identityKey: identity,
  signingKey: 'sign-$identity',
  deviceSignature: 'sig-$identity',
  oneTimeKey: otk,
  isFallback: false,
);

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

/// The fake server, with sentHash on its answers to this phone's send or edit.
class _HashingRepository extends FakeEncryptedMessageRepository {
  _HashingRepository({required super.self});

  final returned = <String>[];

  /// The server accepts the edit, but its answer never arrives.
  bool loseEditAnswer = false;

  Message _hashed(Message m, String ciphertext) {
    final hash = 'hash-$ciphertext';
    returned.add(hash);
    return Message(
      id: m.id,
      conversationId: m.conversationId,
      senderId: m.senderId,
      body: m.body,
      createdAt: m.createdAt,
      replyTo: m.replyTo,
      forwarded: m.forwarded,
      editedAt: m.editedAt,
      sentHash: hash,
    );
  }

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String ciphertext,
    required int olmType,
    String? replyTo,
    bool forwarded = false,
    String? attachmentPath,
    String? earlier,
  }) async {
    final r = await super.send(
      id: id,
      conversationId: conversationId,
      ciphertext: ciphertext,
      olmType: olmType,
      replyTo: replyTo,
      forwarded: forwarded,
      attachmentPath: attachmentPath,
      earlier: earlier,
    );
    return switch (r) {
      Ok(:final value) => Ok(_hashed(value, ciphertext)),
      Err() => r,
    };
  }

  @override
  Future<Result<Message>> edit({
    required String id,
    required String ciphertext,
    required int olmType,
  }) async {
    final r = await super.edit(
      id: id,
      ciphertext: ciphertext,
      olmType: olmType,
    );
    if (loseEditAnswer) return const Err(offline);
    return switch (r) {
      Ok(:final value) => Ok(_hashed(value, ciphertext)),
      Err() => r,
    };
  }
}

/// One run of the app over the on-phone [store].
class App {
  App(this.store) {
    engine = FakeSessionEngine(queue: queue)..sessions['u2'] = {'idk-bob'};
    chat.conversationsResult = const Ok([
      Conversation(id: 'c1', other: bob),
      Conversation(id: 'g1', title: 'Hikers', other: bob),
    ]);
    dir.identityAnswer = Ok(keysOf('idk-bob'));
    dir.claimAnswer = Ok(keysOf('idk-bob', otk: 'otk-1'));
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: queue),
        messageStoreProvider.overrideWith((ref) => store),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(keys),
        queuedCiphertextsProvider.overrideWithValue(queue),
        sessionEngineProvider.overrideWithValue(engine),
        encryptedMessageRepositoryProvider.overrideWithValue(enc),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
  }

  final DriftMessageStore store;
  final queue = MemorySendQueueStore();
  late final FakeSessionEngine engine;
  final chat = ChatFake(self: 'u1');
  final log = <String>[];
  late final dir = FakeKeyDirectory(log);
  late final keys = FakeEngine(log);
  final enc = _HashingRepository(self: me.userId);
  late final ProviderContainer c;

  SendQueueController get q => c.read(sendQueueProvider.notifier);

  /// Opens [conv] and keeps its messages alive.
  Future<void> open(String conv) async {
    // One row only the server has: seeing it means the first page landed.
    final landed = 'landed-$conv';
    (chat.history[conv] ??= <Message>[]).add(
      Message(
        id: landed,
        conversationId: conv,
        senderId: 'u2',
        body: 'landed',
        createdAt: DateTime.utc(2025),
      ),
    );
    c.read(openConversationProvider.notifier).open(conv);
    c.listen(messagesProvider, (_, _) {});
    await until(
      'the first page of $conv to have landed',
      () => shown().any((m) => m.id == landed),
    );
  }

  List<Message> shown() => c.read(messagesProvider).value ?? const [];
}

/// Waits for the thing itself, not for a time.
Future<void> until(String what, FutureOr<bool> Function() done) async {
  final clock = Stopwatch()..start();
  while (!await done()) {
    if (clock.elapsed > const Duration(seconds: 30)) {
      fail('still waiting after 30 s for: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<List<Map<String, Object?>>> select(
  DriftMessageStore store,
  String sql,
) => store.run<List<Map<String, Object?>>>(
  [],
  (db) async => [for (final r in await db.customSelect(sql).get()) r.data],
);

Future<List<Map<String, Object?>>> backupSent(DriftMessageStore store) =>
    select(store, 'SELECT * FROM backup_sent');

/// Every stored row, outside backup_sent, that holds [id] in some column.
Future<List<Map<String, Object?>>> rowsOf(
  DriftMessageStore store,
  String id,
) async {
  final tables = await select(
    store,
    "SELECT name FROM sqlite_master WHERE type = 'table'",
  );
  return [
    for (final t in tables)
      if (t['name'] != 'backup_sent')
        for (final row in await select(store, 'SELECT * FROM "${t['name']}"'))
          if (row.values.contains(id)) row,
  ];
}

Future<App> start() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final store = h.open(owner: 'u1', key: key);
  addTearDown(store.close);
  final a = App(store);
  await until(
    'the signed-in user',
    () => a.c.read(currentUserIdProvider) != null,
  );
  return a;
}

void main() {
  test('an accepted locked send: one backup_sent row with the hash of what '
      'was sent', () async {
    final a = await start();
    await a.open('c1');
    final m = a.q.enqueue('c1', body: 'meet at 6');
    await until(
      'the sent hash of the first send',
      () async =>
          (await backupSent(a.store)).any((x) => x['message_id'] == m.id),
    );

    expect(a.enc.sends, hasLength(1), reason: 'setup: sent locked');
    final rows = await backupSent(a.store);
    expect(rows, hasLength(1));
    expect(rows.single['message_id'], m.id);
    expect(rows.single['cipher_hash'], a.enc.returned.single);
  });

  test('forwarding a locked text: the sender\'s phone stores the text, not the '
      'placeholder, with one backup_sent row', () async {
    final a = await start();
    final source = Message(
      id: 'src1',
      conversationId: 'g1',
      senderId: 'u2',
      body: 'see you there',
      createdAt: DateTime(2026, 10, 19),
    );
    a.chat.history['g1'] = [source];
    await a.open('g1');

    final r = await a.c.read(messagesProvider.notifier).forward(source, ['c1']);
    await until(
      'the sent hash of the forwarded text',
      () async => (await backupSent(a.store)).isNotEmpty,
    );

    expect(r, isA<Ok<void>>());
    final id = a.enc.sends.single.id;
    final values = [for (final row in await rowsOf(a.store, id)) ...row.values];
    expect(
      values.whereType<String>().where((v) => v.contains('see you there')),
      isNotEmpty,
      reason: 'the forwarded text is not stored',
    );
    expect(values, isNot(contains(lockedBodyPlaceholder)));
    final rows = await backupSent(a.store);
    expect(rows.where((x) => x['message_id'] == id), hasLength(1));
    expect(rows.single['cipher_hash'], a.enc.returned.single);
  });

  test('an edit whose answer is lost, then the echo with the old body: the old '
      'text is not saved as current', () async {
    final a = await start();
    await a.open('c1');
    final m = a.q.enqueue('c1', body: 'old text');
    await until(
      'the sent hash of the first send',
      () async =>
          (await backupSent(a.store)).any((x) => x['message_id'] == m.id),
    );
    final oldCipherHash = (await backupSent(a.store)).single['cipher_hash'];

    a.enc.loseEditAnswer = true;
    final sent = a.shown().where((x) => x.id == m.id).single;
    final r = await a.c
        .read(messagesProvider.notifier)
        .editMessage(sent, 'new text');
    await until(
      'the lost edit to be taken back on screen',
      () => a.shown().any((x) => x.id == m.id && x.body == 'old text'),
    );
    expect(r, isA<Err<Message>>(), reason: 'setup: the answer is lost');
    expect(a.enc.edits, hasLength(1), reason: 'setup: the server got it');

    final storedBefore = '${await rowsOf(a.store, m.id)}';
    final current = a.shown().where((x) => x.id == m.id).single;
    // The server's copy of the message carries no sentHash.
    final echoed = Message(
      id: current.id,
      conversationId: current.conversationId,
      senderId: current.senderId,
      body: 'old text',
      createdAt: current.createdAt,
    );
    a.chat.history['c1'] = [echoed];
    a.chat.serverEdit(echoed, 'old text');
    await until(
      'the echo to be shown and stored',
      () async =>
          a.shown().any((x) => x.id == m.id && x.editedAt != null) &&
          '${await rowsOf(a.store, m.id)}' != storedBefore,
    );

    expect(
      a.shown().where((x) => x.id == m.id).single.editedAt,
      isNotNull,
      reason: 'setup: the echo arrived',
    );
    expect(
      '${await rowsOf(a.store, m.id)}',
      isNot(storedBefore),
      reason: 'setup: the echo was stored',
    );
    expect(
      (await backupSent(a.store)).where(
        (x) => x['message_id'] == m.id && x['cipher_hash'] != oldCipherHash,
      ),
      isEmpty,
      reason: 'the old text is paired with the edited cipher hash',
    );
  });
}

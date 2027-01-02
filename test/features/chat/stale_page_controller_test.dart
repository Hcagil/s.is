// The stale page controller test: verifies that a message sent while the
// server is slow is removed from the UI and the store after the server
// responds with the old content.
//
// The test uses the same support helpers as the sent_hash_controller_test
// but adds a fake server that delays its answers and counts stale
// responses. The hashing repository records the history of sent messages
// so we can verify that the message was removed from the store.

// ignore_for_file: library_private_types_in_public_api
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message_store.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/session_engine.dart';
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

  void leave() => state = const AsyncData(SignedOut());
}

/// The fake server, with sentHash on its answers to this phone's send or edit.
class _HashingRepository extends FakeEncryptedMessageRepository {
  _HashingRepository({required super.self});
  _Server? server;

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
    if (r case Ok(:final value)) {
      (server!.history[conversationId] ??= <Message>[]).add(
        Message(
          id: value.id,
          conversationId: value.conversationId,
          senderId: value.senderId,
          body: value.body,
          createdAt: value.createdAt,
          ciphertext: ciphertext,
          olmType: olmType,
        ),
      );
    }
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

/// The server that delays its answers and counts stale responses.
class _Server extends ChatFake {
  _Server() : super(self: 'u1');

  Completer<void>? gate;
  int staleAnswers = 0;

  /// Whether messagesBefore answers from [history], like the server.
  bool answersBefore = false;

  @override
  Future<Result<List<Message>>> messagesBefore(
    String conversationId,
    DateTime before, {
    int limit = 500,
  }) async {
    if (!answersBefore) {
      return super.messagesBefore(conversationId, before, limit: limit);
    }
    final rows = history[conversationId] ?? const <Message>[];
    final filtered = rows.where((m) => !m.createdAt.isAfter(before)).toList();
    final result = filtered.length > limit
        ? filtered.sublist(filtered.length - limit)
        : filtered;
    return Ok(result);
  }

  /// The real repository opens locked rows before answering.
  Future<List<Message>> Function(List<Message>)? opened;

  Future<Result<List<Message>>> _open(Result<List<Message>> r) async =>
      switch (r) {
        Ok(:final value) when opened != null => Ok(await opened!(value)),
        _ => r,
      };

  @override
  Future<Result<List<Message>>> messagesAround(
    String conversationId,
    Message anchor,
  ) async => _open(await super.messagesAround(conversationId, anchor));

  /// Rows the change feed hands out on its next answer.
  List<Message> feed = [];

  /// Change feed: one answer with the rows as they stood when asked, then empty.
  Completer<void>? changeGate;
  int changesAsked = 0;
  int changesAnswered = 0;

  @override
  Future<Result<ChangeCursor?>> newestChange() async =>
      Ok(ChangeCursor(DateTime.utc(2026), 'old1'));

  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    changesAsked++;
    // The real repository opens feed rows too.
    final rows = opened == null ? feed : await opened!(feed);
    feed = [];
    final g = changeGate;
    if (g != null) await g.future;
    changesAnswered++;
    return Ok(
      ChangePage(
        rows,
        rows.isEmpty
            ? null
            : ChangeCursor(DateTime.utc(2026, 1, 2), rows.last.id),
      ),
    );
  }

  /// Plain (group) sends are stored too, like the database does.
  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    final r = await super.send(
      id: id,
      conversationId: conversationId,
      body: body,
      replyTo: replyTo,
      preview: preview,
    );
    if (r case Ok(:final value)) {
      (history[conversationId] ??= <Message>[]).add(value);
    }
    return r;
  }

  @override
  Future<Result<List<Message>>> messages(String id) async {
    final r = await super.messages(id);
    final g = gate;
    if (g != null) {
      await g.future;
      staleAnswers++;
    }
    return _open(r);
  }
}

/// Looks again until [look] passes: a slow machine may be late, never wrong.
Future<void> lookAgain(FutureOr<void> Function() look) async {
  final end = DateTime.now().add(const Duration(seconds: 20));
  while (true) {
    try {
      await look();
      return;
    } on TestFailure {
      if (DateTime.now().isAfter(end)) rethrow;
    } on StateError {
      if (DateTime.now().isAfter(end)) rethrow;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// One run of the app over the on-phone [store].
/// A received locked text opens exactly once, like a real one-time key.
class OnceEngine extends FakeSessionEngine {
  OnceEngine({super.queue});
  String? plain;

  @override
  Future<Result<String>> decrypt({
    required String peerUserId,
    required String peerIdentityKey,
    required String ciphertext,
    required int olmType,
    PlaintextSave? save,
  }) async {
    final text = plain;
    plain = null;
    if (text == null) return const Err(DeniedFailure());
    await save?.writer?.call(text);
    return Ok(text);
  }
}

class App {
  App(this.store, [_Server? server, MessageStore? seen])
    : chat = server ?? _Server() {
    enc.server = chat;
    chat.opened = (rows) => c.read(messageOpenerProvider).open(rows);
    engine = OnceEngine(queue: queue)..sessions['u2'] = {'idk-bob'};
    chat.conversationsResult = const Ok([
      Conversation(id: 'c1', other: bob),
      Conversation(id: 'g1', title: 'Hikers', other: bob),
    ]);
    dir.identityAnswer = Ok(keysOf('idk-bob'));
    dir.claimAnswer = Ok(keysOf('idk-bob', otk: 'otk-1'));
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: queue),
        messageStoreProvider.overrideWith((ref) => seen ?? store),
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
  late final OnceEngine engine;
  final _Server chat;
  final log = <String>[];
  late final dir = FakeKeyDirectory(log);
  late final keys = FakeEngine(log);
  final enc = _HashingRepository(self: me.userId);
  late final ProviderContainer c;

  SendQueueController get q => c.read(sendQueueProvider.notifier);

  /// Opens [conv] and keeps its messages alive.
  Future<void> open(String conv) async {
    c.read(openConversationProvider.notifier).open(conv);
    c.listen(messagesProvider, (_, _) {});
    await settle();
  }

  List<Message> shown() => c.read(messagesProvider).value ?? const [];
}

/// Real time for the async fakes and the store's file IO.
Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 2000));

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

/// Polls [done] every 20 ms, fails after 20 s.
Future<void> until(String what, FutureOr<bool> Function() done) async {
  final start = DateTime.now();
  while (true) {
    if (await done()) return;
    if (DateTime.now().difference(start) > const Duration(seconds: 90)) {
      fail('timeout: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// 2 s quiet delay.
Future<void> quiet() => Future<void>.delayed(const Duration(seconds: 2));

Future<App> start() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final store = h.open(owner: 'u1', key: key);
  addTearDown(store.close);
  final a = App(store);
  await settle();
  return a;
}

void main() {
  for (final conv in ['c1', 'g1']) {
    for (final withHistory in [false, true]) {
      test('stale page for $conv withHistory=$withHistory', () async {
        final a = await start();
        if (withHistory) {
          a.chat.history[conv] = [
            Message(
              id: 'old1',
              conversationId: conv,
              senderId: 'u2',
              body: 'earlier',
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          ];
        }
        a.chat.gate = Completer<void>();
        a.c.read(openConversationProvider.notifier).open(conv);
        a.c.listen(messagesProvider, (_, _) {});
        await quiet();

        final m = a.q.enqueue(conv, body: 'old text');
        await until(
          'sent',
          () => a.enc.sends.isNotEmpty || a.chat.sent.isNotEmpty,
        );
        await quiet();

        final held = a.chat.gate!;
        a.chat.gate = Completer<void>(); // later reads stay unanswered
        held.complete();
        await until('page', () => a.chat.staleAnswers > 0);
        await quiet();

        await lookAgain(() async {
          expect(
            a.shown().map((x) => x.body),
            contains('old text'),
            reason: 'left the screen',
          );
        });

        await lookAgain(() async {
          final rows = await select(
            a.store,
            "SELECT body FROM messages WHERE id = '${m.id}'",
          );
          expect(rows.map((r) => r['body']), [
            'old text',
          ], reason: 'gone from the store');
        });

        if (conv == 'c1') {
          await lookAgain(() async {
            expect(
              (await backupSent(a.store)).where((r) => r['message_id'] == m.id),
              hasLength(1),
            );
          });
        }

        // Leave the chat and come back.
        a.chat.gate = null;
        a.c
            .read(openConversationProvider.notifier)
            .open(conv == 'c1' ? 'g1' : 'c1');
        await quiet();
        a.c.read(openConversationProvider.notifier).open(conv);
        await quiet();

        await lookAgain(() async {
          expect(
            a.shown().map((x) => x.body),
            contains('old text'),
            reason: 'still present after reopening',
          );
        });
      });
    }
  }
}

// One run of the app around the send, edit and forward roads of a chat that may
// have been private once. Only what goes over the wire is judged: the fake
// server's received rows (chat = plain, enc = locked) and the waiting list.
// The "was private" mark is read through cipherChatMemoryProvider.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/encrypted_reply_controller.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/encrypted_reply.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import 'encrypted_send_fakes.dart';
import 'fakes.dart';
import 'key_directory_fakes.dart';
import 'memory_send_queue_store.dart';
import 'security_code_fakes.dart';
import 'video_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const bob = Member(userId: 'u2', displayName: 'Bob');
const bob2 = Member(userId: 'u9', displayName: 'Ida');
const offline = NetworkFailure('No connection', retryable: true);

/// The direct chat c1 and the group g1 as they normally are.
const direct = Conversation(id: 'c1', other: bob);
const group = Conversation(id: 'g1', title: 'Hikers', other: bob);

ClaimedKeys keysOf(String identity, {String otk = ''}) => ClaimedKeys(
  identityKey: identity,
  signingKey: 'sign-$identity',
  deviceSignature: 'sig-$identity',
  oneTimeKey: otk,
  isFallback: false,
);

/// The "was private" mark. [broken]: it cannot be read (store busy or broken).
class Mark extends FakeSecurityCodeStore {
  Mark({bool private = true}) {
    if (private) held['c1'] = DateTime.utc(2026, 1, 1);
  }
  bool broken = false;

  /// The write fails (store busy): nothing is kept.
  bool failWrites = false;

  /// Runs while the mark is being read (something else happens meanwhile).
  void Function()? onAsk;

  @override
  Future<void> markHeld(String conversationId, DateTime at) async {
    if (failWrites) {
      calls.add('markHeld:$conversationId');
      throw StateError('store busy');
    }
    await super.markHeld(conversationId, at);
  }

  @override
  Future<DateTime?> heldSince(String conversationId) async {
    final answer = await super.heldSince(conversationId);
    onAsk?.call();
    if (broken) throw StateError('store busy');
    return answer;
  }
}

/// What the server can answer about c1 that would make a chat without a mark
/// send plain.
final plainAnswers = <(String, void Function(Rig))>[
  (
    'the answer gives the chat a title',
    (a) => a.chat.conversationsResult = const Ok([
      Conversation(id: 'c1', title: 'Trip', other: bob),
      group,
    ]),
  ),
  (
    'the answer says the partner has no keys',
    (a) {
      a.dir.identityAnswer = const Ok(null);
      // A session would say that this phone locked for them before.
      a.engine.sessions.clear();
    },
  ),
];

/// The lookup itself fails.
final failedLookups = <(String, void Function(Rig))>[
  ('the key lookup fails', (a) => a.dir.identityAnswer = const Err(offline)),
  (
    'the chat list cannot be read',
    (a) => a.chat.conversationsResult = const Err(offline),
  ),
];

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);

  void emit(SessionState s) => state = AsyncData(s);
}

/// A queue store that lets something happen while saved bytes are read.
class HookQueue extends MemorySendQueueStore {
  void Function()? onCipher;

  /// Runs as the engine stores the locked bytes, inside a successful encrypt.
  void Function()? onWrite;

  @override
  bool write(String userId, String id, String ciphertext, int olmType) {
    final kept = super.write(userId, id, ciphertext, olmType);
    onWrite?.call();
    return kept;
  }

  @override
  Future<QueuedCiphertext?> ciphertextOf(String userId, String id) async {
    final answer = await super.ciphertextOf(userId, id);
    onCipher?.call();
    return answer;
  }
}

/// The native side of the notification reply: replies wait until taken.
class Intake implements EncryptedReplyIntake {
  final waiting = <PendingReply>[];
  final _arrivals = StreamController<void>.broadcast();

  @override
  Future<List<PendingReply>> take() async {
    final out = List.of(waiting);
    waiting.clear();
    return out;
  }

  @override
  Stream<void> get arrivals => _arrivals.stream;
}

/// One run of the app. [queue] and [mark] outlive it, as the on-phone store
/// does: a restart is `dispose()` then a new Rig with the same two.
/// [answer] sets what the server says before anything is read.
class Rig {
  Rig({
    MemorySendQueueStore? queue,
    Mark? mark,
    void Function(Rig)? answer,
    Intake? intake,
    List<Override> extra = const [],
  }) : queue = queue ?? MemorySendQueueStore(),
       mark = mark ?? Mark() {
    chat.conversationsResult = const Ok([direct, group]);
    dir.identityAnswer = Ok(keysOf('idk-bob'));
    dir.claimAnswer = Ok(keysOf('idk-bob', otk: 'otk-1'));
    engine = FakeSessionEngine(queue: this.queue)..sessions['u2'] = {'idk-bob'};
    answer?.call(this);
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: this.queue),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(keys),
        queuedCiphertextsProvider.overrideWithValue(this.queue),
        sessionEngineProvider.overrideWithValue(engine),
        encryptedMessageRepositoryProvider.overrideWithValue(enc),
        cipherChatMemoryProvider.overrideWithValue(this.mark),
        securityCodeStoreProvider.overrideWithValue(this.mark),
        if (intake != null)
          encryptedReplyIntakeProvider.overrideWithValue(intake),
        ...extra,
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    c.listen(draftsProvider, (_, _) {});
    if (intake != null) c.listen(encryptedReplySenderProvider, (_, _) {});
  }

  final MemorySendQueueStore queue;
  final Mark mark;
  final chat = ChatFake(self: me.userId);
  final log = <String>[];
  late final dir = FakeKeyDirectory(log);
  late final keys = FakeEngine(log);
  late final FakeSessionEngine engine;
  final enc = FakeEncryptedMessageRepository(self: me.userId);
  late final ProviderContainer c;

  SendQueueController get q => c.read(sendQueueProvider.notifier);

  /// The text waiting in the typing box of [conv].
  String draft(String conv) =>
      c.read(draftsProvider.notifier).draftFor(conv).text;

  /// The "not sent" notice of [conv]; reading it clears it.
  Failure? notice(String conv) =>
      c.read(draftsProvider.notifier).consumeFailure(conv);

  /// Another member signs in on the same phone.
  void switchAccount() =>
      (c.read(sessionControllerProvider.notifier) as _SignedIn).emit(
        const Allowed(bob2),
      );

  /// Ids in the waiting list of [conv].
  List<String> queued(String conv) => [
    for (final m in c.read(sendQueueProvider)[conv] ?? const <Message>[]) m.id,
  ];

  /// Opens [conv] and keeps its messages alive.
  Future<void> open(WidgetTester t, String conv) async {
    c.read(openConversationProvider.notifier).open(conv);
    c.listen(messagesProvider, (_, _) {});
    await hop(t);
  }

  /// Every text that reached the server unlocked, from any road.
  List<String> get plain => [
    for (final s in chat.sent) 'send ${s.conversationId}: ${s.body}',
    for (final e in chat.edits) 'edit ${e.messageId}: ${e.body}',
    for (final f in chat.forwarded)
      'forward ${f.messageId} to ${f.conversationIds}',
  ];
}

/// Lets the async fakes answer (the mark fake answers after 1 ms).
Future<void> hop(WidgetTester t) async {
  for (var i = 0; i < 5; i++) {
    for (var j = 0; j < 10; j++) {
      await t.pump(const Duration(milliseconds: 1));
    }
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

/// Ends a test: closes [app] and lets the retry ladder's timers run out.
Future<void> settle(WidgetTester t, [Rig? app]) async {
  app?.c.dispose();
  await t.pump(const Duration(seconds: 30));
  await hop(t);
}

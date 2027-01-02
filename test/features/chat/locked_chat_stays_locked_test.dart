// A locked chat stays locked, and a verified person's new keys wait for the
// member. REAL: TextLocker, send queue, edit, forward, reactions, Olm engine,
// encrypted on-phone store, signature check. FAKE: only the server side.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../crypto/data/drift_session_engine_test.dart' show Phone;
import '../../support/encrypted_send_fakes.dart';
import '../../support/fakes.dart';
import '../../support/key_directory_fakes.dart' show FakeKeyDirectory;
import '../../support/memory_send_queue_store.dart';
import '../../support/reaction_fakes.dart';
import '../../support/video_fakes.dart';

const mineId = '00000000-0000-4000-8000-00000000000a';
const hersId = '00000000-0000-4000-8000-00000000000b';
const me = Member(userId: mineId, displayName: 'Deniz');
const elif = Member(userId: hersId, displayName: 'Elif');

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);
}

class _Key implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async =>
      List<int>.generate(32, (i) => (i * 7 + 36) % 256);
  @override
  Future<void> delete() async {}
}

Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 400));

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late Phone mine, hers, other;
  late DriftSecurityCodeStore memory;
  late FakeKeyDirectory dir;
  late FakeEncryptedMessageRepository locked;
  late ChatFake plain;
  late ReactionFake reactions;
  late ProviderContainer c;
  late Message first;

  /// A one-to-one chat that already holds a locked text, person Verified.
  setUp(() async {
    mine = await Phone.make(mineId);
    hers = await Phone.make(hersId);
    other = await Phone.make(hersId);
    final olm = OlmKeyEngine();
    memory = DriftSecurityCodeStore(
      store: mine.store,
      sessions: olm,
      pickleKey: _Key(),
    );
    dir = FakeKeyDirectory([]);
    final k = hers.keys();
    dir.identityAnswer = Ok(k);
    dir.claimAnswer = Ok(k);
    locked = FakeEncryptedMessageRepository(self: mineId);
    plain = ChatFake(self: mineId)
      ..conversationsResult = const Ok([Conversation(id: 'c1', other: elif)]);
    reactions = ReactionFake();
    final queue = MemorySendQueueStore();
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: queue),
        chatRepositoryProvider.overrideWithValue(plain),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        reactionRepositoryProvider.overrideWithValue(reactions),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(olm),
        queuedCiphertextsProvider.overrideWithValue(queue),
        sessionEngineProvider.overrideWithValue(mine.engine),
        securityCodeStoreProvider.overrideWithValue(memory),
        cipherChatMemoryProvider.overrideWithValue(memory),
        sendGuardProvider.overrideWithValue(memory),
        encryptedMessageRepositoryProvider.overrideWithValue(locked),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    c.read(openConversationProvider.notifier).open('c1');
    c.listen(messagesProvider, (_, _) {});
    c.listen(reactionsProvider, (_, _) {});
    await settle();

    c.read(sendQueueProvider.notifier).enqueue('c1', body: 'first secret');
    await settle();
    expect(locked.sends, hasLength(1), reason: 'setup: first text is locked');
    expect(plain.sent, isEmpty, reason: 'setup: nothing readable');
    await memory.markHeld('c1', DateTime.now());
    await memory.markVerified(
      hersId,
      VerifiedKeys(curve25519: k.identityKey, ed25519: k.signingKey),
    );
    expect(await memory.heldSince('c1'), isNotNull);
    expect(await memory.verified(hersId), isNotNull);
    first = locked.rows.values.single.withPlain('first secret', null);
  });

  Failure? failureOf(Result<Object?> r) => switch (r) {
    Err(:final failure) => failure,
    Ok() => null,
  };

  void nothingReadableLeft() {
    expect(plain.sent, isEmpty);
    expect(plain.edits, isEmpty);
    expect(plain.forwarded, isEmpty);
    expect(reactions.setCalls, isEmpty);
  }

  Future<String?> opens(Phone p, int i) async {
    final s = locked.sends[i];
    return switch (await p.engine.decrypt(
      peerUserId: mineId,
      peerIdentityKey: mine.identityKey,
      ciphertext: s.ciphertext,
      olmType: s.olmType,
    )) {
      Ok(:final value) => value,
      Err() => null,
    };
  }

  group('the server says the other person has no keys', () {
    setUp(() => dir.identityAnswer = const Ok(null));

    test('text: not sent, the reason is shown and the text is kept', () async {
      c.read(sendQueueProvider.notifier).enqueue('c1', body: 'second secret');
      await settle();
      nothingReadableLeft();
      expect(locked.sends, hasLength(1));
      final drafts = c.read(draftsProvider.notifier);
      expect(drafts.consumeFailure('c1'), isA<PeerKeysMissingFailure>());
      expect(drafts.draftFor('c1').text, 'second secret');
    });

    test('edit, forward and reaction: not sent', () async {
      final messages = c.read(messagesProvider.notifier);
      expect(
        failureOf(await messages.editMessage(first, 'edited secret')),
        isA<PeerKeysMissingFailure>(),
      );
      expect(
        failureOf(await messages.forward(first, ['c1'])),
        isA<PeerKeysMissingFailure>(),
      );
      expect(
        failureOf(
          await c.read(reactionsProvider.notifier).react(first.id, '🔥'),
        ),
        isA<PeerKeysMissingFailure>(),
      );
      nothingReadableLeft();
    });

    test('goes out locked once the keys are back', () async {
      c.read(sendQueueProvider.notifier).enqueue('c1', body: 'again');
      await settle();
      dir.identityAnswer = Ok(hers.keys());
      c.read(sendQueueProvider.notifier).enqueue('c1', body: 'again');
      await settle();
      nothingReadableLeft();
      expect(await opens(hers, 0), contains('first secret'));
      expect(await opens(hers, 1), contains('again'));
    });

    // Each single trace of a locked chat is enough on its own.
    for (final (name, wipe) in <(String, List<String>)>[
      (
        'only the session',
        ["DELETE FROM meta WHERE key LIKE 'held:%' OR key LIKE 'verified:%'"],
      ),
      (
        'only the held mark',
        [
          "DELETE FROM olm_sessions",
          "DELETE FROM meta WHERE key LIKE 'verified:%'",
        ],
      ),
      (
        'only the verified mark',
        [
          "DELETE FROM olm_sessions",
          "DELETE FROM meta WHERE key LIKE 'held:%'",
        ],
      ),
    ]) {
      test('$name is left on the phone: still not sent', () async {
        for (final s in wipe) {
          await mine.exec(s);
        }
        final r = await c
            .read(textLockerProvider)
            .lock(conversationId: 'c1', messageId: 'x', text: 'secret');
        expect(failureOf(r), isA<PeerKeysMissingFailure>());
      });
    }

    test('no trace of a locked chat: plain, as before', () async {
      await mine.exec('DELETE FROM olm_sessions');
      await mine.exec(
        "DELETE FROM meta WHERE key LIKE 'held:%' OR key LIKE 'verified:%'",
      );
      final r = await c
          .read(textLockerProvider)
          .lock(conversationId: 'c1', messageId: 'x', text: 'hello');
      expect(r, isA<Ok<QueuedCiphertext?>>());
      expect(failureOf(r), isNull);
    });

    test('the store cannot be read: not sent', () async {
      await mine.store.close();
      final r = await c
          .read(textLockerProvider)
          .lock(conversationId: 'c1', messageId: 'x', text: 'secret');
      // It waits: nothing is known about the chat now.
      expect(
        failureOf(r),
        isA<NetworkFailure>().having((f) => f.retryable, 'retryable', isTrue),
      );
    });
  });

  group('a verified person has new keys', () {
    late ClaimedKeys fresh;
    setUp(() {
      fresh = other.keys();
      dir.identityAnswer = Ok(fresh);
      dir.claimAnswer = Ok(fresh);
    });

    Future<Failure?> send(String text) async {
      c.read(sendQueueProvider.notifier).enqueue('c1', body: text);
      await settle();
      return c.read(draftsProvider.notifier).consumeFailure('c1');
    }

    test(
      'nothing goes out, the change is recorded, the text is kept',
      () async {
        expect(await send('for the old phone'), isA<PeerKeysChangedFailure>());
        expect(locked.sends, hasLength(1));
        nothingReadableLeft();
        expect(await memory.verified(hersId), isNull);
        expect((await memory.keyChange(hersId))?.wasVerified, isTrue);
        expect(await memory.waitsForDecision(hersId), isTrue);
        expect(
          c.read(draftsProvider.notifier).draftFor('c1').text,
          'for the old phone',
        );
        // Asking again does not wear it down.
        expect(await send('once more'), isA<PeerKeysChangedFailure>());
        expect(locked.sends, hasLength(1));
      },
    );

    test('a message from the new phone does not lift the wait', () async {
      final opened = await other.engine.createOutbound(mineId, mine.keys());
      expect(opened, isA<Ok<String>>());
      final hello = (await other.engine.encrypt(
        mineId,
        'hi',
        peerIdentityKey: mine.identityKey,
      ) as Ok).value;
      final read = await mine.engine.decrypt(
        peerUserId: hersId,
        peerIdentityKey: other.identityKey,
        ciphertext: hello.ciphertext as String,
        olmType: hello.olmType as int,
      );
      expect(read, isA<Ok<String>>());
      expect(await send('secret'), isA<PeerKeysChangedFailure>());
      expect(locked.sends, hasLength(1));
      expect((await memory.keyChange(hersId))?.wasVerified, isTrue);
    });

    test('the code can be compared before anything is sent; then it goes locked to the new phone only', () async {
      await send('secret');
      c.listen(securityCodeProvider(hersId), (_, _) {});
      final s = await c.read(
        securityCodeProvider(hersId).future,
      ) as SecurityCodeReady;
      expect((s.waits, s.verified), (true, false));
      expect(s.peerKeys.curve25519, other.identityKey);
      await c.read(securityCodeActionsProvider).markVerified(hersId, s.digits);
      expect(await memory.waitsForDecision(hersId), isFalse);
      expect(await send('secret'), isNull);
      expect(await opens(other, 1), contains('secret'));
      expect(await opens(hers, 1), isNull);
      nothingReadableLeft();
    });

    test('Send without checking lets it go locked, not verified', () async {
      await send('secret');
      await c.read(securityCodeActionsProvider).acceptNewKeys(hersId);
      expect(await send('secret'), isNull);
      expect(await opens(other, 1), contains('secret'));
      expect(await memory.verified(hersId), isNull);
    });

    test(
      'a person who was never verified: goes to the new keys as before',
      () async {
        await memory.clearVerified(hersId);
        expect(await send('secret'), isNull);
        expect(await opens(other, 1), contains('secret'));
      },
    );
  });
}

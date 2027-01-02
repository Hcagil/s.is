// A one-to-one chat that is not on the chat list (deleted while something of it
// still waits): the server names the other member, and every kind leaves locked
// or not at all. REAL: TextLocker, Olm engine, encrypted on-phone store, mark.
// FAKE: only the server side.
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/domain/poll_ballot.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/domain/security_code_store.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../crypto/data/drift_session_engine_test.dart' show Phone;
import '../../support/fakes.dart';
import '../../support/key_directory_fakes.dart' show FakeKeyDirectory;
import '../../support/video_fakes.dart';

const mineId = '00000000-0000-4000-8000-00000000000a';
const hersId = '00000000-0000-4000-8000-00000000000b';

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: mineId, displayName: 'Deniz'));
}

class _Key implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async =>
      List<int>.generate(32, (i) => (i * 7 + 36) % 256);
  @override
  Future<void> delete() async {}
}

class _Chat extends ChatFake implements DirectPeerRepository {
  _Chat() : super(self: mineId);
  Result<String> peer = const Ok(hersId);
  final asked = <String>[];

  @override
  Future<Result<String>> directPeer(String conversationId) async {
    asked.add(conversationId);
    return peer;
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late DriftSecurityCodeStore memory;
  late FakeKeyDirectory dir;
  late _Chat chat;
  late ProviderContainer c;

  setUp(() async {
    final mine = await Phone.make(mineId);
    final hers = await Phone.make(hersId);
    final olm = OlmKeyEngine();
    memory = DriftSecurityCodeStore(
      store: mine.store,
      sessions: olm,
      pickleKey: _Key(),
    );
    dir = FakeKeyDirectory([]);
    final k = hers.keys();
    final keys = Ok<ClaimedKeys?>(
      ClaimedKeys(
        identityKey: k.identityKey,
        signingKey: k.signingKey,
        deviceSignature: k.deviceSignature,
        oneTimeKey: k.oneTimeKey,
        isFallback: k.isFallback,
        lockLevel: myLockLevel,
      ),
    );
    dir.identityAnswer = keys;
    dir.claimAnswer = keys;
    chat = _Chat()..conversationsResult = const Ok([]);
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(olm),
        sessionEngineProvider.overrideWithValue(mine.engine),
        securityCodeStoreProvider.overrideWithValue(memory),
        cipherChatMemoryProvider.overrideWithValue(memory),
        sendGuardProvider.overrideWithValue(memory),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
  });

  TextLocker locker() => c.read(textLockerProvider);

  final kinds = <String, Future<Result<QueuedCiphertext?>> Function()>{
    'a text': () =>
        locker().lock(conversationId: 'c1', messageId: 'm1', text: 'secret'),
    'another kind': () => locker().lockContent(
      conversationId: 'c1',
      messageId: 'm1',
      content: const LockedContent(text: 'a card', contact: true),
    ),
    'a reaction': () => locker().lockReaction(
      conversationId: 'c1',
      messageId: 'm1',
      emoji: '👍',
    ),
    'a vote': () => locker().lockBallot(
      conversationId: 'c1',
      ballot: const PollBallot(
        messageId: 'm1',
        userId: mineId,
        seq: 1,
        choices: {0},
      ),
    ),
  };

  for (final MapEntry(key: kind, value: send) in kinds.entries) {
    test('$kind: locked for the member the server names', () async {
      final r = await send();
      expect(r, isA<Ok<QueuedCiphertext?>>());
      expect((r as Ok<QueuedCiphertext?>).value, isNotNull);
      expect(chat.asked, isNotEmpty);
      expect(await memory.heldSince('c1'), isNotNull);
    });

    for (final marked in [false, true]) {
      test('$kind: no keys, marked=$marked: refused, never readable', () async {
        if (marked) await memory.markHeld('c1', DateTime.utc(2026));
        dir.identityAnswer = const Ok(null);
        final r = await send();
        expect(r, isA<Err<QueuedCiphertext?>>());
        expect(
          (r as Err<QueuedCiphertext?>).failure,
          marked ? isA<PeerKeysMissingFailure>() : isA<DeniedFailure>(),
        );
      });
    }
  }

  test('it may be locked: a file is not taken for a readable one', () async {
    expect(
      await locker().mayLock('c1'),
      isA<Ok<bool>>().having((r) => r.value, 'value', isTrue),
    );
  });

  test('the server cannot be reached: it waits', () async {
    chat.peer = const Err(NetworkFailure('offline'));
    final r = await kinds['a text']!();
    expect((r as Err<QueuedCiphertext?>).failure, isA<NetworkFailure>());
  });

  test('a group locked before is never locked for one person', () async {
    await memory.markHeld(groupHeldSlot('c1'), DateTime.utc(2026));
    final r = await kinds['a text']!();
    expect(
      (r as Err<QueuedCiphertext?>).failure,
      isA<PeerKeysMissingFailure>(),
    );
    expect(dir.claims, isEmpty);
  });

  test('on the list and without keys: readable, as before', () async {
    chat.conversationsResult = const Ok([
      Conversation(
        id: 'c1',
        other: Member(userId: hersId, displayName: 'Elif'),
      ),
    ]);
    dir.identityAnswer = const Ok(null);
    final r = await kinds['a text']!();
    expect((r as Ok<QueuedCiphertext?>).value, isNull);
    expect(chat.asked, isEmpty);
  });
}

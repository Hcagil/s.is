import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

import '../../support/fakes.dart';
import '../../support/gated_lock_fakes.dart';
import '../../support/key_directory_fakes.dart';
import '../../support/video_fakes.dart';
import '../../support/wait_for.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const next = Member(userId: 'u3', displayName: 'Nil');
const bob = Member(userId: 'u2', displayName: 'Bob');
const direct = Conversation(id: 'c1', other: bob);

ClaimedKeys keysOf(String identity, {String otk = ''}) => ClaimedKeys(
  identityKey: identity,
  signingKey: 'sign-$identity',
  deviceSignature: 'sig-$identity',
  oneTimeKey: otk,
  isFallback: false,
);

class World {
  World() {
    chat.conversationsResult = const Ok([direct]);
    dir.identityAnswer = Ok(keysOf('idk-bob'));
    dir.claimAnswer = Ok(keysOf('idk-bob', otk: 'otk-1'));
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: queue),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        sessionControllerProvider.overrideWith(() => session),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(keys),
        queuedCiphertextsProvider.overrideWithValue(queue),
        sessionEngineProvider.overrideWithValue(engine),
        messageOpenerProvider.overrideWithValue(opener),
      ],
    );
  }

  final session = DrivenSession(const Allowed(me));
  final chat = GatedChat();
  final log = <String>[];
  late final dir = GatedDir(log);
  late final keys = GatedKeys(log);
  final queue = GatedQueue();
  final opener = GatedOpener();
  late final engine = GatedEngine(queue: queue);
  late final ProviderContainer c;

  void hasSession() => engine.sessions['u2'] = {'idk-bob'};
}

Future<Result<QueuedCiphertext?>> switchDuring(
  World w,
  Gate g, {
  bool queued = false,
}) async {
  await w.c.read(sessionControllerProvider.future);
  w.c.listen(currentUserIdProvider, (_, _) {});
  final result = w.c
      .read(textLockerProvider)
      .lock(
        conversationId: 'c1',
        messageId: 'm1',
        text: 'secret of A',
        queued: queued,
      );
  for (var i = 0; i < 100 && !g.reached; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
  expect(g.reached, isTrue, reason: 'setup: the wait was not reached');
  w.session.set(const SignedOut());
  await waitFor(
    () => w.c.read(currentUserIdProvider) == null,
    () => 'the sign-out never reached currentUserIdProvider',
  );
  w.session.set(const Allowed(next));
  await waitFor(
    () => w.c.read(currentUserIdProvider) != null,
    () => 'the next member never reached currentUserIdProvider',
  );
  g.open.complete();
  expect(
    await result,
    isA<Err<QueuedCiphertext?>>(),
    reason: "the signed-out person's text must not go on",
  );
  return result;
}

void main() {
  test('switch during the chat list read: no key lookup', () async {
    final w = World();
    final g = Gate();
    w.c.listen(conversationListProvider, (_, _) {});
    w.chat.gate = g;
    await switchDuring(w, g);
    expect(w.dir.identities, isEmpty);
  });

  test('switch during the saved ciphertext read: no key lookup', () async {
    final w = World();
    final g = Gate();
    w.hasSession();
    await w.queue.save('u1', [
      QueuedRecord(id: 'm1', conversationId: 'c1', createdAt: DateTime(2026)),
    ]);
    w.queue.gate = g;
    await switchDuring(w, g, queued: true);
    expect(w.dir.identities, isEmpty);
  });

  test('switch during the key check: nothing is locked', () async {
    final w = World();
    final g = Gate();
    w.hasSession();
    w.keys.gate = g;
    await switchDuring(w, g);
    expect(w.engine.encrypts, isEmpty);
  });

  test(
    'switch during a first lock with no session: no key is claimed',
    () async {
      final w = World();
      final g = Gate();
      w.hasSession();
      w.engine.encryptAnswers.add(const Err(SessionPendingFailure()));
      w.engine.encryptGate = g;
      await switchDuring(w, g);
      expect(w.dir.claims, isEmpty);
    },
  );

  test('switch during the claim: nothing is opened or created', () async {
    final w = World();
    final g = Gate();
    w.dir.claimGate = g;
    await switchDuring(w, g);
    expect(w.opener.calls, 0);
    expect(w.engine.outbound, isEmpty);
  });

  test(
    'switch while waiting messages are opened: no session is created',
    () async {
      final w = World();
      final g = Gate();
      w.opener.gate = g;
      await switchDuring(w, g);
      expect(w.engine.outbound, isEmpty);
    },
  );

  test('switch during a saved ciphertext read that fails: refused', () async {
    final w = World();
    final g = Gate();
    w.hasSession();
    await w.queue.save('u1', [
      QueuedRecord(id: 'm1', conversationId: 'c1', createdAt: DateTime(2026)),
    ]);
    w.queue.gate = g;
    w.queue.fail = true;
    final r = await switchDuring(w, g, queued: true);
    expect((r as Err<QueuedCiphertext?>).failure, isA<DeniedFailure>());
    expect(w.engine.encrypts, isEmpty);
  });

  test('switch while the phone says it cannot write: refused', () async {
    final w = World();
    final g = Gate();
    w.hasSession();
    w.engine.writable = false;
    w.engine.encryptAnswers.add(const Err(SessionPendingFailure()));
    w.engine.probeGate = g;
    final r = await switchDuring(w, g);
    expect((r as Err<QueuedCiphertext?>).failure, isA<DeniedFailure>());
    expect(w.engine.encrypts, hasLength(1));
    expect(w.dir.claims, isEmpty);
  });

  test('switch while the session is created: nothing is locked', () async {
    final w = World();
    final g = Gate();
    w.engine.outboundGate = g;
    final running = switchDuring(w, g);
    while (!g.reached) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final before = w.engine.encrypts.length;
    await running;
    expect(
      w.engine.encrypts.length,
      before,
      reason: 'no encrypt after the switch',
    );
  });
}

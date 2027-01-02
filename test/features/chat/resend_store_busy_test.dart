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
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/drift_session_engine.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/encrypted_send_fakes.dart';
import '../../support/fakes.dart';
import '../../support/key_directory_fakes.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart';

const me = Member(userId: 'u1', displayName: 'Maya');
const bob = Member(userId: 'u2', displayName: 'Bob');

/// The real ciphertext reader. While [busy] another connection holds the file
/// for the length of the read only, so the next step could still write.
class BusyCiphertexts implements QueuedCiphertexts {
  BusyCiphertexts(this.real, this.lock);
  final DriftSendQueueStore real;
  final sql.Database Function() lock;
  bool busy = false;
  int asked = 0;

  /// The first read after this turns true is busy, and so are the next ones
  /// until [busy] is set false again.
  bool Function()? busyOnRetry;

  @override
  Future<QueuedCiphertext?> ciphertextOf(String userId, String id) async {
    if (busyOnRetry?.call() ?? false) {
      busy = true;
      busyOnRetry = null;
    }
    if (!busy) return real.ciphertextOf(userId, id);
    asked++;
    final raw = lock();
    try {
      return await real.ciphertextOf(userId, id);
    } finally {
      raw.execute('ROLLBACK');
      raw.close();
    }
  }
}

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore store;
  late DriftSendQueueStore queue;
  late BusyCiphertexts gate;
  late FakeEncryptedMessageRepository enc;
  late ProviderContainer c;

  sql.Database lock() {
    final raw = sql.sqlite3.open(h.file.path);
    raw.execute('PRAGMA key = "x\'$key\'";');
    raw.select('SELECT count(*) FROM sqlite_master');
    raw.execute('BEGIN EXCLUSIVE');
    return raw;
  }

  /// [line]: start the waiting-line controller too.
  Future<void> app({bool line = true}) async {
    h = await StoreHarness.create();
    key = await h.newKey();
    store = h.open(owner: 'u1', key: key);
    addTearDown(store.close);
    final olm = OlmKeyEngine();
    final mine = await olm.create();
    expect(
      await DriftOlmPickleStore(store).save(mine.pickle(FakePickleKeys.key)),
      isTrue,
    );
    final theirs = await olm.create();
    theirs.generateOneTimeKeys(3);
    ClaimedKeys keys(String otk) => ClaimedKeys(
      identityKey: theirs.identityKey,
      signingKey: theirs.signingKey,
      deviceSignature: theirs.sign(
        deviceStatement('u2', theirs.identityKey, theirs.signingKey),
      ),
      oneTimeKey: otk,
      isFallback: false,
    );
    final dir = FakeKeyDirectory(<String>[]);
    dir.identityAnswer = Ok(keys(''));
    dir.claimAnswer = Ok(keys(theirs.unpublishedOneTimeKeys.first));
    queue = DriftSendQueueStore(store);
    gate = BusyCiphertexts(queue, lock);
    enc = FakeEncryptedMessageRepository(self: me.userId);
    final chat = ChatFake(self: me.userId)
      ..conversationsResult = const Ok([Conversation(id: 'c1', other: bob)]);
    c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: queue),
        queuedCiphertextsProvider.overrideWithValue(gate),
        messageStoreProvider.overrideWithValue(store),
        chatRepositoryProvider.overrideWithValue(chat),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        sessionControllerProvider.overrideWith(
          () => DrivenSession(const Allowed(me)),
        ),
        keyEngineProvider.overrideWithValue(olm),
        keyDirectoryProvider.overrideWithValue(dir),
        sessionEngineProvider.overrideWithValue(
          DriftSessionEngine(
            store: store,
            keys: olm,
            sessions: olm,
            pickleKey: FakePickleKeys(),
          ),
        ),
        encryptedMessageRepositoryProvider.overrideWithValue(enc),
      ],
    );
    addTearDown(c.dispose);
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    if (line) c.listen(sendQueueProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
  }

  Future<Result<QueuedCiphertext?>> lockText() => c
      .read(textLockerProvider)
      .lock(
        conversationId: 'c1',
        messageId: 'm1',
        text: 'hello',
        card: null,
        queued: true,
      );

  Future<void> until(bool Function() done) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (!done()) {
      if (DateTime.now().isAfter(end)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  test('a second try while the saved bytes cannot be read: an error, then the SAME bytes', () async {
    await app(line: false);
    await queue.save('u1', [
      QueuedRecord(id: 'm1', conversationId: 'c1', createdAt: DateTime(2026)),
    ]);
    final first = await lockText();
    final bytes = ((first as Ok<QueuedCiphertext?>).value)!.ciphertext;
    gate.busy = true;
    final second = await lockText();
    gate.busy = false;
    expect(gate.asked, greaterThan(0));
    expect(second, isA<Err<QueuedCiphertext?>>());
    expect(
      (await DriftSendQueueStore(store).ciphertextOf('u1', 'm1'))?.ciphertext,
      bytes,
    );
    final third = await lockText();
    expect(((third as Ok<QueuedCiphertext?>).value)!.ciphertext, bytes);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('in the waiting line: not sent while busy, stays, later goes out with the SAME bytes', () async {
    await app();
    enc.sendAnswers.add(
      const Err(NetworkFailure('No connection', retryable: true)),
    );
    gate.busyOnRetry = () => enc.sends.isNotEmpty;
    final m = c.read(sendQueueProvider.notifier).enqueue('c1', body: 'once');
    await until(() => gate.asked > 0);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final sentWhileBusy = enc.sends.length;
    final queuedWhileBusy = (c.read(sendQueueProvider)['c1'] ?? const [])
        .map((x) => x.id)
        .toList();
    gate.busy = false;
    expect(sentWhileBusy, 1);
    expect(queuedWhileBusy, [m.id]);
    await until(() => enc.sends.length >= 2);
    expect(enc.sends[1].ciphertext, enc.sends[0].ciphertext);
  }, timeout: const Timeout(Duration(minutes: 2)));
}

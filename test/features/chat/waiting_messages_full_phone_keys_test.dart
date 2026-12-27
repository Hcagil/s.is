// X3, a phone that cannot save: the REAL session engine on a REAL encrypted
// store. Both tests are red until the
// repair is built.
// "Full" means every row insert, update and delete fails while reads work, so
// a probe write is only caught when it really writes a row (a PRAGMA, or an
// UPDATE that matches no row, is not refused here).
// testWidgets for its fake clock (the retry ladder).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/conversation.dart';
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
import '../crypto/data/drift_session_engine_test.dart' show Phone;

import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';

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
  void emit(SessionState s) => state = AsyncData(s);
}

class _Limited extends FakeKeyDirectory {
  _Limited(super.log);
  int limitFrom = 6;
  @override
  Future<Result<ClaimedKeys?>> claim(String userId) async {
    final r = await super.claim(userId);
    return claims.length >= limitFrom ? const Err(SearchLimitFailure()) : r;
  }
}

class HeldListChat extends ChatFake {
  HeldListChat() : super(self: 'u1');
  Completer<void>? listGate;
  int listReads = 0;
  @override
  Future<Result<List<Conversation>>> conversations() async {
    listReads++;
    final gate = listGate;
    if (gate != null) await gate.future;
    return super.conversations();
  }
}

/// What [phoneTest] closes when a test ends.
final apps = <App>[];
final phones = <Phone>[];

/// One run of the app. [queue] outlives it, as the on-phone store does.
class App {
  App(this.queue, Phone alice, ClaimedKeys bobKeys) {
    dir.identityAnswer = Ok(bobKeys);
    dir.claimAnswer = Ok(bobKeys);
    chat.conversationsResult = const Ok([
      Conversation(id: 'c1', other: bob),
      Conversation(id: 'g1', title: 'Hikers', other: bob),
    ]);
    c = ProviderContainer.test(
      overrides: [
        ...videoOverrides(store: queue),
        chatRepositoryProvider.overrideWithValue(chat),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        sessionControllerProvider.overrideWith(_SignedIn.new),
        keyDirectoryProvider.overrideWithValue(dir),
        keyEngineProvider.overrideWithValue(OlmKeyEngine()),
        queuedCiphertextsProvider.overrideWithValue(queue),
        sessionEngineProvider.overrideWithValue(alice.engine),
        messageStoreProvider.overrideWithValue(alice.store),
        encryptedMessageRepositoryProvider.overrideWithValue(enc),
      ],
    );
    apps.add(this);
    phones.add(alice);
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(sendQueueProvider, (_, _) {});
  }

  final dynamic queue;
  final chat = HeldListChat();
  final log = <String>[];
  late final dir = _Limited(log);
  final enc = FakeEncryptedMessageRepository(self: me.userId);
  late final ProviderContainer c;

  SendQueueController get q => c.read(sendQueueProvider.notifier);
  List<String> queued(String conv) => [
    for (final m in c.read(sendQueueProvider)[conv] ?? const <Message>[]) m.id,
  ];

  /// Opens [conv] and keeps its messages alive.
  Future<void> open(WidgetTester t, String conv) async {
    c.read(openConversationProvider.notifier).open(conv);
    c.listen(messagesProvider, (_, _) {});
    await hop(t);
  }

  List<Message> shown() => c.read(messagesProvider).value ?? const [];
}

/// Microtasks, zero timers and a little real time for the async fakes.
Future<void> hop(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    for (var j = 0; j < 10; j++) {
      await t.pump();
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
}

/// A full phone: reads work, every row insert, update and delete fails.
Future<void> full(Phone p, bool on) => p.store.run<void>(null, (db) async {
  final tables = await db.customSelect('''
SELECT name FROM sqlite_master WHERE type = 'table'
AND name NOT LIKE 'sqlite_%' AND sql NOT LIKE 'CREATE VIRTUAL%' AND name NOT LIKE 'messages_fts_%'
''').get();
  for (final row in tables) {
    final n = row.data['name'] as String;
    for (final op in ['INSERT', 'UPDATE', 'DELETE']) {
      await db.customStatement(
        on
            ? '''CREATE TRIGGER full_${n}_$op BEFORE $op ON $n BEGIN SELECT RAISE(ABORT, 'disk full'); END'''
            : '''DROP TRIGGER IF EXISTS full_${n}_$op''',
      );
    }
  }
});

/// Starts [full] and pumps until it is done: awaiting it inside runAsync
/// deadlocks when a store call of the app is waiting for a pump.
Future<void> setFull(WidgetTester t, Phone p, bool on) async {
  var done = false;
  final work = full(p, on).whenComplete(() => done = true);
  // A loaded machine (whole folder run) needs more than 300 steps.
  for (var i = 0; i < 3000 && !done; i++) {
    await t.pump(const Duration(milliseconds: 100));
    await hop(t);
  }
  expect(done, isTrue, reason: 'setup: the store did not answer');
  await work;
}

/// A test that closes its app and store while pumps still run, also after a
/// failed check: the store's own teardown waits for open store calls, and
/// they are answered only by a pump, so it would hang instead of failing.
void phoneTest(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      try {
        await body(t);
      } finally {
        for (final a in apps) {
          a.c.dispose();
        }
        var open = phones.length;
        for (final p in phones) {
          unawaited(p.store.close().whenComplete(() => open--));
        }
        apps.clear();
        phones.clear();
        for (var i = 0; i < 3000 && open > 0; i++) {
          await t.pump(const Duration(milliseconds: 100));
          await hop(t);
        }
        expect(open, 0, reason: 'cleanup: a store call never ended');
      }
    });

void main() {
  Future<void> wait(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await t.pump(const Duration(seconds: 1));
      await hop(t);
    }
  }

  /// Waits for the thing itself, at most [limit] seconds of the test's clock.
  Future<int> until(
    WidgetTester t,
    bool Function() done, {
    int limit = 400,
  }) async {
    var s = 0;
    while (s < limit && !done()) {
      await wait(t, 1);
      s++;
    }
    return s;
  }

  phoneTest(
    'X3: a phone that cannot save uses up no key, and the text goes once when saving works again',
    (t) async {
      late Phone alice;
      late Phone other;
      await t.runAsync(() async {
        alice = await Phone.make('u1');
        other = await Phone.make('u2');
      });
      final a = App(DriftSendQueueStore(alice.store), alice, other.keys());
      await hop(t);
      await setFull(t, alice, true);
      a.q.enqueue('c1', body: 'kept back');
      await wait(t, 600);
      expect(
        a.dir.claims,
        isEmpty,
        reason: 'keys claimed while the phone cannot save',
      );
      expect(a.queued('c1'), hasLength(1), reason: 'still waits');
      expect(a.enc.sends, isEmpty);
      expect(a.chat.sent, isEmpty);
      expect(
        a.dir.identities,
        isNotEmpty,
        reason: 'setup: the app tried to lock the text',
      );
      await setFull(t, alice, false);
      await until(t, () => a.enc.sends.isNotEmpty && a.queued('c1').isEmpty);
      await wait(t, 75);
      expect(a.enc.sends, hasLength(1), reason: 'sent once');
      expect(a.queued('c1'), isEmpty);
      expect(a.chat.sent, isEmpty);
      a.c.dispose();
      await t.pump(const Duration(minutes: 2));
    },
  );

  phoneTest('X3: the search limit keeps texts waiting that left from memory', (
    t,
  ) async {
    late Phone alice;
    late Phone other;
    await t.runAsync(() async {
      alice = await Phone.make('u1');
      other = await Phone.make('u2');
    });
    final line = MemorySendQueueStore()..saveError = Exception('disk full');
    final a = App(line, alice, other.keys());
    await hop(t);
    a.dir.limitFrom = 1;
    a.q.enqueue('c1', body: 'one');
    await hop(t);
    a.q.enqueue('c1', body: 'two');
    await until(t, () => a.dir.claims.isNotEmpty);
    await wait(t, 120);
    expect(a.dir.claims, isNotEmpty, reason: 'setup: the limit was answered');
    expect(a.queued('c1'), hasLength(2), reason: 'both still wait');
    expect(a.enc.sends, isEmpty);
    expect(a.chat.sent, isEmpty);
    a.dir.limitFrom = 1000;
    final took = await until(
      t,
      () => a.enc.sends.length >= 2 && a.queued('c1').isEmpty,
    );
    debugPrint('both sent $took s after the limit');
    await wait(t, 75);
    expect(a.enc.sends, hasLength(2), reason: 'both go after the limit, once');
    expect(a.queued('c1'), isEmpty);
    a.c.dispose();
    await t.pump(const Duration(minutes: 2));
  });

  phoneTest(
    'X3: after the search limit the next question comes a minute later, not every few seconds, and the text goes once',
    (t) async {
      // 1.
      late Phone alice;
      late Phone other;
      await t.runAsync(() async {
        alice = await Phone.make('u1');
        other = await Phone.make('u2');
      });

      // 2.
      final line = MemorySendQueueStore()..saveError = Exception('disk full');
      final a = App(line, alice, other.keys());
      await hop(t);

      // 3.
      a.dir.limitFrom = 1;
      a.q.enqueue('c1', body: 'one'); // only ONE enqueue in the whole test

      // 4.
      final asked = <int>[];
      for (var s = 1; s <= 200; s++) {
        final before = a.dir.claims.length;
        await wait(t, 1);
        // More real time per counted second: the work behind a question is real,
        // and lag here would be counted as fake seconds.
        for (var i = 0; i < 4; i++) {
          await hop(t);
        }
        if (a.dir.claims.length > before) asked.add(s);
      }

      // 5.
      expect(a.dir.claims, isNotEmpty, reason: 'setup: the limit was answered');
      debugPrint('claims at seconds $asked');

      // 6.
      final all = asked.where((s) => s >= 8).toList();
      expect(all.length, greaterThanOrEqualTo(3), reason: 'still asks: $asked');
      for (var i = 1; i < all.length; i++) {
        expect(
          all[i] - all[i - 1],
          greaterThanOrEqualTo(59),
          reason: 'asked again too soon: $asked',
        );
        expect(
          all[i] - all[i - 1],
          lessThanOrEqualTo(75),
          reason: 'asked too late: $asked',
        );
      }

      // 7.
      expect(a.queued('c1'), hasLength(1));
      expect(a.enc.sends, isEmpty);
      expect(a.chat.sent, isEmpty);

      // 8.
      a.dir.limitFrom = 1000;
      final took = await until(
        t,
        () => a.enc.sends.isNotEmpty && a.queued('c1').isEmpty,
      );
      debugPrint('sent $took s after the limit');
      expect(a.enc.sends, hasLength(1));
      expect(a.queued('c1'), isEmpty);
      await wait(t, 200);
      expect(a.enc.sends, hasLength(1), reason: 'sent once only');
      expect(a.chat.sent, isEmpty);

      // 9.
      a.c.dispose();
      await t.pump(const Duration(minutes: 2));
    },
  );
}

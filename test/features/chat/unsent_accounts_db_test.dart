// The unsent text and other accounts, other sends, and the real database.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/data/store/drift_draft_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/shared_location.dart';

import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import '../../support/held_send_chat.dart' show HeldSendChat;
import '../../support/offline_app.dart';
import '../../support/offline_net.dart';
import '../../support/video_fakes.dart';
import '../../support/voice_fakes.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));
const other = Member(userId: 'u2', displayName: 'Bob');

class Switching extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(me);

  void go(SessionState s) {
    state = AsyncData(s);
  }
}

/// A full phone: reads work, every row insert, update and delete fails.
Future<void> full(DriftMessageStore store, bool on) => store.run<void>(null, (
  db,
) async {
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
Future<void> setFull(WidgetTester t, DriftMessageStore store, bool on) async {
  var done = false;
  final work = full(store, on).whenComplete(() => done = true);
  for (var i = 0; i < 300 && !done; i++) {
    await t.pump(const Duration(milliseconds: 100));
    await hop(t);
  }
  expect(done, isTrue, reason: 'setup: the store did not answer');
  await work;
}

Future<void> vsettle(WidgetTester t) async {
  await vhop(t);
  await t.pump(const Duration(milliseconds: 60));
  await vhop(t);
}

Future<void> vhop(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump();
  }
}

Future<ProviderContainer> startVoice(
  WidgetTester t,
  HeldSendChat chat,
  FileRepoFake files,
  VoiceRecorderFake rec,
  VoiceTranscriberFake tr,
  DictationFake dict,
) async {
  final devices = DeviceFilesFake();
  final c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(),
      ...voiceOverrides(recorder: rec, transcriber: tr, dictation: dict),
      chatRepositoryProvider.overrideWithValue(chat),
      chatFileRepositoryProvider.overrideWithValue(files),
      deviceFilesProvider.overrideWithValue(devices),
      sessionControllerProvider.overrideWith(Switching.new),
    ],
  );
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(voiceCaptureProvider, (_, _) {});
  c.listen(draftsProvider, (_, _) {});
  await vhop(t);
  await t.pump(const Duration(milliseconds: 1));
  expect(c.read(sessionControllerProvider).value, isA<Allowed>());
  return c;
}

class FailedSaves implements SendQueueStore {
  FailedSaves(this.inner);
  final SendQueueStore inner;
  int failed = 0;

  @override
  Future<List<QueuedRecord>> load(String userId) => inner.load(userId);

  @override
  Future<void> save(String userId, List<QueuedRecord> records) async {
    try {
      await inner.save(userId, records);
    } catch (e) {
      failed++;
      rethrow;
    }
  }

  @override
  Future<void> clear() => inner.clear();
}

void main() {
  late Directory dir;
  late String key;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Message old(String id, String body, int min) => Message(
    id: id,
    conversationId: 'c1',
    senderId: 'ub',
    body: body,
    createdAt: DateTime.now().toUtc().subtract(Duration(minutes: min)),
  );

  Future<NetChat> start(WidgetTester t, Net net, {List<Message>? history}) =>
      startApp(
        t,
        net: net,
        dir: dir,
        key: key,
        rows: [
          Conversation(
            id: 'c1',
            other: bob,
            lastMessage: 'old two',
            lastMessageAt: DateTime.now().toUtc().subtract(
              const Duration(minutes: 5),
            ),
            lastSenderId: 'ub',
          ),
        ],
        history: history ?? [old('h1', 'old one', 10), old('h2', 'old two', 5)],
      );

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
    await hop(t);
  }

  Future<void> open(WidgetTester t) async {
    for (
      var i = 0;
      i < 50 && byKey('conversation-c1').evaluate().isEmpty;
      i++
    ) {
      await hop(t);
    }
    await t.tap(byKey('conversation-c1'));
    await hop(t);
  }

  Future<void> wait(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  DriftMessageStore dbStore() => driftStore('u1', dir, key);

  testWidgets(
    'the chat deleted and back again: the new unsent text is there after a reload and a kill, the old one is not',
    (WidgetTester t) async {
      // (1) Start app, open chat, type old words, simulate app kill
      final chat = await start(t, Net());
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      await open(t);
      await t.enterText(byKey('composer-field'), 'old words');
      await wait(t, 2);
      await t.binding.handlePopRoute();
      await wait(t, 2);

      // (2) Delete the chat
      final row = c.read(conversationListProvider).value!.single;
      c.read(chatDeleteProvider.notifier).start([row]);
      await wait(t, 8); // undo time is 5s
      await hop(t);
      expect(byKey('conversation-c1'), findsNothing);

      // (3) New message from Bob brings chat back
      chat.conversationsResult = Ok([row]);
      unawaited(c.read(conversationListProvider.notifier).refresh());
      await wait(t, 3);
      await hop(t);

      // (4) Reopen, check composer, type new words, refresh list
      await open(t);
      await wait(t, 2);
      await hop(t);
      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;
      expect(box(), isEmpty, reason: 'the old text is back');
      await t.enterText(byKey('composer-field'), 'new words');
      await wait(t, 2);
      unawaited(c.read(conversationListProvider.notifier).refresh());
      await wait(t, 3);
      expect(box(), equals('new words'));

      // (5) Close and restart, verify new words persist
      await close(t);
      await start(t, Net());
      await open(t);
      await wait(t, 3);
      await hop(t);
      expect(box(), equals('new words'));
      await close(t);
    },
  );
  testWidgets(
    'dictated words that arrive after the change of account do not land under the new one',
    (WidgetTester t) async {
      final chat = HeldSendChat();
      final files = FileRepoFake();
      final rec = VoiceRecorderFake();
      final tr = VoiceTranscriberFake();
      final dict = DictationFake();
      final c = await startVoice(t, chat, files, rec, tr, dict);
      final notifier = c.read(voiceCaptureProvider.notifier);
      notifier.toggleMode();
      unawaited(notifier.begin('c1', 'tr_TR'));
      await vsettle(t);
      await vhop(t);
      expect(dict.localeTag, 'tr_TR');

      final s = c.read(sessionControllerProvider.notifier) as Switching;
      s.go(const SignedOut());
      await vhop(t);
      s.go(const Allowed(other));
      await vhop(t);
      expect(c.read(sessionControllerProvider).value, isA<Allowed>());

      dict.hear('late words of A');
      await vsettle(t);
      await vhop(t);
      expect(c.read(draftsProvider.notifier).draftFor('c1').text, isEmpty);

      await t.pump(const Duration(minutes: 11));
    },
  );
  testWidgets(
    'a file and a place sent into a chat that was never opened leave its unsent text alone',
    (WidgetTester t) async {
      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;
      // First run: send text, wait, close
      await start(t, Net());
      await open(t);
      await t.enterText(byKey('composer-field'), 'kept words');
      await wait(t, 2);
      await hop(t);
      await close(t);

      // Second run: enqueue file and location without opening chat
      await start(t, Net());
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      final f = File('${dir.path}/a.pdf')..writeAsBytesSync([1, 2, 3]);
      c
          .read(sendQueueProvider.notifier)
          .enqueueFile(
            'c1',
            PickedFile(
              id: 'f1',
              path: f.path,
              name: 'a.pdf',
              mime: 'application/pdf',
              size: 3,
            ),
          );
      c
          .read(sendQueueProvider.notifier)
          .enqueueLocation(
            'c1',
            const SharedLocation(lat: 41.0, lng: 29.0, name: 'Cafe Ada'),
          );
      await wait(t, 3);
      await hop(t);
      await open(t);
      await wait(t, 3);
      await hop(t);
      expect(find.textContaining('a.pdf', findRichText: true), findsWidgets);
      expect(find.textContaining('Cafe Ada', findRichText: true), findsWidgets);
      expect(box(), 'kept words');
      await close(t);

      // Third run: open chat and verify text persists
      await start(t, Net());
      await open(t);
      await wait(t, 3);
      await hop(t);
      expect(box(), 'kept words');
      await close(t);
    },
  );
  testWidgets(
    'a message being edited is not kept as unsent text after a kill',
    (WidgetTester t) async {
      final own = Message(
        id: 'mine',
        conversationId: 'c1',
        senderId: 'u1',
        body: 'see you at 5',
        createdAt: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      );

      String box() =>
          t.widget<TextField>(byKey('composer-field')).controller!.text;

      await start(t, Net(), history: [own]);
      await open(t);
      await t.enterText(byKey('composer-field'), 'my draft');
      await wait(t, 2);
      await hop(t);

      await t.longPress(byKey('message-mine'));
      await wait(t, 2);
      await hop(t);
      await t.tap(byKey('menu-edit'));
      await wait(t, 2);
      await hop(t);
      expect(box(), 'see you at 5');
      await t.enterText(byKey('composer-field'), 'see you at 6');
      await wait(t, 2);
      await hop(t);

      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await wait(t, 2);
      await hop(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await close(t);
      await start(t, Net(), history: [own]);
      await open(t);
      await wait(t, 3);
      await hop(t);
      expect(box(), 'my draft');
      await close(t);
    },
  );
  test('an upgrade that died half way (drafts table there, version still 5) loses no unsent text', () async {
    final s1 = dbStore();
    await DriftDraftStore(s1).save('u1', 'c1', 'half typed', null);
    await DriftSendQueueStore(s1).save('u1', [
      QueuedRecord(
        id: 'q1',
        conversationId: 'c1',
        createdAt: DateTime.utc(2026, 3, 1),
        body: 'waiting words',
      ),
    ]);

    // Set the version to 5 and close the store
    await s1.run<void>(null, (db) async {
      await db.customStatement('PRAGMA user_version = 5');
    });
    await s1.close();

    // Reopen the store and verify upgrade to 6
    final s2 = dbStore();
    expect(
      await s2.run<int>(-1, (db) async {
        final row = await db.customSelect('PRAGMA user_version').getSingle();
        return row.read<int>('user_version');
      }),
      6,
    );

    // Verify draft and send queue contents are preserved
    expect((await DriftDraftStore(s2).load('u1', 'c1'))?.text, 'half typed');
    expect((await DriftSendQueueStore(s2).load('u1')).map((r) => r.body), [
      'waiting words',
    ]);

    await s2.close();
  });
  testWidgets(
    'every save fails, network up: the text is sent once, and nothing twice after a restart',
    (WidgetTester t) async {
      final net = Net();
      late FailedSaves queue;
      await startApp(
        t,
        net: net,
        dir: dir,
        key: key,
        rows: [Conversation(id: 'c1', other: bob)],
        history: const [],
        wrapQueue: (s) => queue = FailedSaves(s),
      );
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      final store = c.read(messageStoreProvider) as DriftMessageStore;
      await open(t);
      await wait(t, 2);
      await hop(t);
      await setFull(t, store, true);
      await t.enterText(byKey('composer-field'), 'during full');
      await wait(t, 2);
      await t.tap(byKey('composer-send'));
      var slice = 0;
      int? firstFail;
      int? sentAt;
      while (slice < 600 && sentAt == null) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
        slice++;
        if (firstFail == null && queue.failed > 0) firstFail = slice;
        if (net.sent.isNotEmpty) sentAt = slice;
      }
      debugPrint(
        'first failed save at $firstFail, sent at $sentAt (100 ms slices)',
      );
      expect(firstFail, isNotNull, reason: 'setup: a save failed');
      expect(sentAt, isNotNull, reason: 'the text left');
      expect(
        sentAt! - firstFail!,
        inInclusiveRange(100, 200),
        reason: 'tenths of a second after the first failed save',
      );
      expect(net.sent, hasLength(1));
      expect(net.rows.single.body, 'during full');
      await setFull(t, store, false);
      await wait(t, 3);
      await hop(t);
      await close(t);
      final net2 = Net();
      await startApp(
        t,
        net: net2,
        dir: dir,
        key: key,
        rows: [Conversation(id: 'c1', other: bob)],
        history: const [],
        wrapQueue: (s) => queue = FailedSaves(s),
      );
      await open(t);
      await wait(t, 30);
      await hop(t);
      expect(net2.sent, isEmpty);
      expect(
        t.widget<TextField>(byKey('composer-field')).controller!.text,
        isEmpty,
      );
      await close(t);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

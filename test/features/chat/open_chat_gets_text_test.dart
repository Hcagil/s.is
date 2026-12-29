// A private message that could not be judged because the phone's store was
// busy gets its text BY ITSELF in the open chat (t_6a9a6e713c). The real
// ignore_for_file: library_private_types_in_public_api
// opener (messageOpenerProvider left as main.dart builds it), the real
// controller and screen, the real store on a file.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_envelope.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/chat/application/security_code_controller.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/fakes.dart';
import '../../support/opener_fakes.dart';
import '../../support/reaction_fakes.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;
import 'held_question_store_busy_test.dart'
    show BusyMemory, locked, plain, until;

const opening = 'Opening message…';

/// What the bubble says for a locked row that is not being opened (the brief
/// calls it "Encrypted message"; the English text on screen is this one).
const encrypted =
    'This message could not be opened. Ask the sender to send it again.';

class _Pickle implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'me', displayName: 'Me'));

  void become(SessionState next) => state = AsyncData(next);
}

class _Keys extends KeyDirectoryController {
  final peer = FakePeerKeys();
  @override
  KeyDirectoryState build() => const KeysIdle();
  @override
  Future<Result<ClaimedKeys?>> identityVerified(String targetUserId) =>
      peer.call(targetUserId);
}

/// Both roads of the real repository: the page read goes through the opener,
/// and the live stream also carries what the opener opens later.
class _Chat extends ChatFake {
  _Chat() : super(self: 'me');
  late ProviderContainer c;
  int reads = 0;
  bool closed = false;

  /// While set, every read after the first waits here.
  Completer<void>? holdLater;

  /// A held read takes its rows BEFORE it waits: a slow, stale answer.
  bool rowsBeforeHold = false;

  /// Live rows go through the opener first, as the real repository does.
  bool openLive = false;

  @override
  Future<Result<List<Message>>> messages(String conversationId) async {
    final n = ++reads;
    final hold = n > 1 ? holdLater : null;
    if (!rowsBeforeHold && hold != null) await hold.future;
    var r = await super.messages(conversationId);
    if (rowsBeforeHold && hold != null) {
      if (r is Ok<List<Message>>) r = Ok(List.of(r.value));
      await hold.future;
    }
    // A held read may be let go as the test ends.
    if (closed) return const Err(NetworkFailure('test over'));
    if (r is! Ok<List<Message>>) return r;
    return Ok(await c.read(messageOpenerProvider).open(r.value));
  }

  /// An edit is an update of a row, not a new one: nothing is counted.
  final pushed = StreamController<Message>.broadcast();

  void edit(Message m) {
    final list = history[m.conversationId]!;
    final index = list.indexWhere((x) => x.id == m.id);
    list[index] = m;
    pushed.add(m);
  }

  @override
  Future<Result<Stream<Message>>> incoming(String conversationId) async {
    final r = await super.incoming(conversationId);
    if (r is! Ok<Stream<Message>>) return r;
    final out = StreamController<Message>.broadcast();
    Stream<Message> opened(Stream<Message> s) => openLive
        ? s.asyncMap(
            (m) async => (await c.read(messageOpenerProvider).open([m])).single,
          )
        : s;
    final live = opened(r.value).listen(out.add, onError: out.addError);
    final edited = opened(
      pushed.stream.where((m) => m.conversationId == conversationId),
    ).listen(out.add, onError: out.addError);
    final later = c
        .read(messageOpenerProvider)
        .reopened
        .where((m) => m.conversationId == conversationId)
        .listen(out.add);
    out.onCancel = () {
      live.cancel();
      edited.cancel();
      later.cancel();
    };
    return Ok(out.stream);
  }

  @override
  Future<Result<Stream<Message>>> incomingAll() async {
    final r = await super.incomingAll();
    if (r is! Ok<Stream<Message>>) return r;
    final out = StreamController<Message>.broadcast();
    final all = r.value.listen(out.add, onError: out.addError);
    final edited = pushed.stream.listen(out.add);
    out.onCancel = () {
      all.cancel();
      edited.cancel();
    };
    return Ok(out.stream);
  }
}

late StoreHarness h;
late String key;
late DriftMessageStore store;

/// The second account's own store.
late DriftMessageStore other;
late DriftSecurityCodeStore codes;
late BusyMemory memory;
late ScriptEngine engine;
late _Chat chat;

/// The engine's own store is busy (for locked rows).
bool engineBusy = false;

sql.Database _lock() {
  final raw = sql.sqlite3.open(h.file.path);
  raw.execute('PRAGMA key = "x\'$key\'";');
  raw.select('SELECT count(*) FROM sqlite_master');
  raw.execute('BEGIN EXCLUSIVE');
  return raw;
}

/// Opens the store on the file, as one app start does.
void startStore() {
  final s = h.open(owner: 'me', key: key);
  addTearDown(s.close);
  store = s;
  codes = DriftSecurityCodeStore(
    store: s,
    sessions: OlmKeyEngine(),
    pickleKey: _Pickle(),
  );
  memory = BusyMemory(codes, _lock);
}

/// A locked row's engine answer: [text], or "my store is busy".
void lockedText(String id, String text) => engine.answer[ct(id)] = () =>
    engineBusy
    ? const Err(SessionStoreFailure())
    : Ok(encodeEnvelope(id: id, text: text));

ProviderContainer mount() {
  final c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(),
      chatRepositoryProvider.overrideWithValue(chat),
      presenceRepositoryProvider.overrideWithValue(PresenceFake()),
      reactionRepositoryProvider.overrideWithValue(ReactionFake()),
      sessionControllerProvider.overrideWith(_SignedIn.new),
      messageStoreProvider.overrideWith(
        (ref) => ref.watch(currentUserIdProvider) == 'you' ? other : store,
      ),
      cipherChatMemoryProvider.overrideWithValue(memory),
      sessionEngineProvider.overrideWithValue(engine),
      keyDirectoryControllerProvider.overrideWith(_Keys.new),
    ],
  );
  chat.c = c;
  addTearDown(() => chat.closed = true);
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(currentUserIdProvider, (_, _) {});
  return c;
}

/// Opens chat c1 at controller level.
Future<ProviderContainer> openController() async {
  final c = mount();
  c.listen(messagesProvider, (_, _) {});
  await c.read(sessionControllerProvider.future);
  c.read(openConversationProvider.notifier).open('c1');
  await c.read(messagesProvider.future);
  return c;
}

String? body(ProviderContainer c, String id) =>
    c.read(messagesProvider).value?.where((m) => m.id == id).firstOrNull?.body;

/// One step of a screen test: fake time moves [ms], then real IO may land.
Future<void> hop(WidgetTester t, [int ms = 10]) async {
  await t.pump(Duration(milliseconds: ms));
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
  await t.pump();
}

/// Hops until [done]; says whether it happened within [tries].
Future<bool> hopUntil(
  WidgetTester t,
  bool Function() done, {
  int tries = 400,
  int ms = 10,
}) async {
  for (var i = 0; i < tries; i++) {
    if (done()) return true;
    await hop(t, ms);
  }
  return done();
}

/// Opens chat [id] on the real MessageScreen.
Future<ProviderContainer> openScreen(WidgetTester t, [String id = 'c1']) async {
  final c = mount();
  // Signed in first, as the app is when a chat is opened.
  await hop(t);
  c.read(openConversationProvider.notifier).open(id);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const MessageScreen(title: 'Bob'),
      ),
    ),
  );
  return c;
}

/// Ends a screen test: no timer of the opener or the screen is left over.
Future<void> closeScreen(WidgetTester t, ProviderContainer c) async {
  await t.pumpWidget(const SizedBox());
  c.dispose();
  await t.pump(const Duration(minutes: 2));
  // Closed while this test's clock still runs: what the store has queued
  // here would never finish in tear-down.
  var closed = false;
  unawaited(store.close().then((_) => closed = true));
  await hopUntil(t, () => closed);
}

bool shows(String id, String text) => find
    .descendant(
      of: find.byKey(ValueKey('message-$id')),
      matching: find.text(text, findRichText: true),
    )
    .evaluate()
    .isNotEmpty;

void main() {
  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    startStore();
    final second = await StoreHarness.create();
    other = second.open(owner: 'you', key: await second.newKey());
    addTearDown(other.close);
    engine = ScriptEngine();
    engineBusy = false;
    chat = _Chat();
    // Private chat: held since minute 100; plain rows before it are old ones.
    await codes.markHeld('c1', at(100));
  });

  group('controller', () {
    test('twin A: a plain row shut while the store is busy gets its text once free, with no other read', () async {
      chat.history['c1'] = [
        plain('p1', t: 1, body: 'before'),
        plain('p2', t: 10, body: 'hidden hello'),
      ];
      chat.holdLater = Completer<void>();
      memory.busy = true;
      final c = await openController();
      expect(
        body(c, 'p2'),
        lockedBodyPlaceholder,
        reason: 'fixture: shut while busy',
      );
      expect(
        memory.asked,
        greaterThan(0),
        reason: 'fixture: the busy memory was asked',
      );
      await memory.free();
      await until(() async => body(c, 'p2') == 'hidden hello');
      expect(body(c, 'p1'), 'before');
      chat.holdLater!.complete();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('T1: the read after the paint judges the shut row before the retry does: the open chat still gets the text', () async {
      chat.history['c1'] = [
        plain('p1', t: 1, body: 'before'),
        plain('p2', t: 10, body: 'hidden hello'),
      ];
      final hold = chat.holdLater = Completer<void>();
      memory.busy = true;
      final c = await openController();
      expect(
        body(c, 'p2'),
        lockedBodyPlaceholder,
        reason: 'fixture: shut while busy',
      );
      await until(() async => chat.reads > 1);
      memory.busy = false;
      hold.complete();
      for (var i = 0; i < 500 && body(c, 'p2') != 'hidden hello'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(
        body(c, 'p2'),
        'hidden hello',
        reason: 'stuck on Encrypted message in the open chat',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('twin B: a locked row whose session is pending shows Opening, then gets its text by itself', () async {
      chat.history['c1'] = [locked('l1', t: 150)];
      var pending = true;
      engine.answer[ct('l1')] = () => pending
          ? const Err(SessionPendingFailure())
          : Ok(encodeEnvelope(id: 'l1', text: 'locked hello'));
      chat.holdLater = Completer<void>(); // no other read may open the row
      final c = await openController();
      expect(engine.calls, isNotEmpty, reason: 'fixture: the engine was asked');
      expect(body(c, 'l1'), lockedBodyPlaceholder);
      expect(
        c.read(openingMessagesProvider).map((m) => m.id),
        contains('l1'),
        reason: 'shows Opening, not Encrypted',
      );
      pending = false;
      for (var i = 0; i < 500 && body(c, 'l1') != 'locked hello'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      expect(body(c, 'l1'), 'locked hello', reason: 'stuck in the open chat');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('T2: a locked row met while the store is busy waits and opens later, it does not say Encrypted', () async {
      chat.history['c1'] = [locked('l1', t: 150)];
      engineBusy = true;
      lockedText('l1', 'locked hello');
      chat.holdLater = Completer<void>(); // no other read may open the row
      final c = await openController();
      expect(engine.calls, isNotEmpty, reason: 'fixture: the engine was asked');
      expect(body(c, 'l1'), lockedBodyPlaceholder);
      final waited = c.read(openingMessagesProvider).any((m) => m.id == 'l1');
      engineBusy = false;
      for (var i = 0; i < 500 && body(c, 'l1') != 'locked hello'; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      expect(
        [waited, body(c, 'l1')],
        [true, 'locked hello'],
        reason: '[shows Opening while busy, text once free]',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('damaged store: the row shut while busy has its text after the next start repairs the store', () async {
      chat.history['c1'] = [plain('p2', t: 10, body: 'hidden hello')];
      chat.holdLater = Completer<void>();
      memory.busy = true;
      final first = await openController();
      expect(
        body(first, 'p2'),
        lockedBodyPlaceholder,
        reason: 'fixture: shut while busy',
      );
      await memory.free();
      first.dispose();
      await store.close();
      final raf = await h.file.open(mode: FileMode.writeOnlyAppend);
      await raf.setPosition(0);
      await raf.writeFrom(List<int>.filled(100, 0));
      await raf.close();
      if (h.wal.existsSync()) h.wal.deleteSync();
      if (h.shm.existsSync()) h.shm.deleteSync();
      startStore();
      chat.holdLater = null;
      final second = await openController();
      await until(() async => body(second, 'p2') == 'hidden hello');
    }, timeout: const Timeout(Duration(minutes: 2)));
    test(
      'a slow read begun before a live edit does not bring the old text back',
      () async {
        chat.history['c1'] = [
          plain('p1', t: 1, body: 'before'),
          plain('p2', t: 10, body: 'hidden hello'),
        ];
        chat.rowsBeforeHold = true;
        chat.openLive = true;
        final hold = chat.holdLater = Completer<void>();
        memory.busy = true;
        final c = await openController();
        expect(body(c, 'p2'), lockedBodyPlaceholder);
        await until(() async => chat.reads > 1);
        memory.busy = false;
        chat.deliver(
          Message(
            id: 'p2',
            conversationId: 'c1',
            senderId: 'bob',
            body: 'new text',
            createdAt: at(10),
            editedAt: at(11),
          ),
        );
        await until(() async => body(c, 'p2') == 'new text');
        final seen = <String?>[];
        c.listen(messagesProvider, (_, _) => seen.add(body(c, 'p2')));
        hold.complete();
        await Future<void>.delayed(const Duration(seconds: 8));
        expect(body(c, 'p2'), 'new text');
        expect(
          seen,
          isNot(contains('hidden hello')),
          reason: 'the old text showed again',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('a live locked row that waited reaches the chat twice and is listed and counted once', () async {
      chat.openLive = true;
      chat.conversationsResult = const Ok([
        Conversation(
          id: 'c1',
          other: Member(userId: 'bob', displayName: 'Bob'),
        ),
      ]);
      chat.holdLater = Completer<void>();
      engineBusy = true;
      lockedText('l1', 'locked hello');
      final c = await openController();
      final unread = <int>[];
      c.listen(conversationListProvider, (_, s) {
        for (final x in s.value ?? const <Conversation>[]) {
          if (x.id == 'c1') unread.add(x.unread);
        }
      }, fireImmediately: true);
      await c.read(conversationListProvider.future);
      chat.deliver(locked('l1', t: 150));
      await until(
        () async => c.read(openingMessagesProvider).any((m) => m.id == 'l1'),
      );
      engineBusy = false;
      await until(() async => body(c, 'l1') == 'locked hello');
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(
        c.read(messagesProvider).value!.where((m) => m.id == 'l1'),
        hasLength(1),
      );
      expect(body(c, 'l1'), 'locked hello');
      expect(
        unread.where((n) => n > 1),
        isEmpty,
        reason: 'counted twice: $unread',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
    test('an edit that cannot be opened yet waits, never shows the old text as edited, and the new text comes by itself', () async {
      chat.openLive = true;
      chat.history['c1'] = [locked('l1', t: 150)];
      lockedText('l1', 'first text');
      var failing = true;
      engine.answer[ct('e1')] = () => failing
          ? const Err(SessionStoreFailure())
          : Ok(encodeEnvelope(id: 'l1', text: 'edited text'));
      final c = await openController();
      await until(() async => body(c, 'l1') == 'first text');
      chat.holdLater = Completer<void>();
      final wrong = <String>[];
      c.listen(messagesProvider, (_, s) {
        for (final m in s.value ?? const <Message>[]) {
          if (m.id == 'l1' && m.editedAt != null && m.body == 'first text') {
            wrong.add(m.body);
          }
        }
      }, fireImmediately: true);
      chat.deliver(
        Message(
          id: 'l1',
          conversationId: 'c1',
          senderId: 'bob',
          body: lockedBodyPlaceholder,
          createdAt: at(150),
          editedAt: at(160),
          ciphertext: ct('e1'),
          olmType: 1,
        ),
      );
      await until(
        () async => engine.calls.any((x) => x.ciphertext == ct('e1')),
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(
        c.read(openingMessagesProvider).map((m) => m.id),
        contains('l1'),
        reason: 'not in the waiting list',
      );
      failing = false;
      await until(() async => body(c, 'l1') == 'edited text');
      expect(wrong, isEmpty, reason: 'old text shown as edited');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('an edit that fails to open twice keeps the old text without the edited mark, then the new text once', () async {
      chat.openLive = true;
      chat.history['c1'] = [locked('l1', t: 150)];
      lockedText('l1', 'first text');
      var asks = 0;
      engine.answer[ct('e1')] = () {
        asks++;
        return asks <= 2
            ? const Err(SessionStoreFailure())
            : Ok(encodeEnvelope(id: 'l1', text: 'edited text'));
      };
      final gate = Completer<void>();
      var started = 0;
      engine.during = (x) async {
        if (x == ct('e1') && ++started == 3) await gate.future;
      };
      final states = <(String, DateTime?)>[];
      final c = await openController();
      await until(() async => body(c, 'l1') == 'first text');
      chat.holdLater = Completer<void>();
      c.listen(messagesProvider, (_, s) {
        for (final m in s.value ?? const <Message>[]) {
          if (m.id == 'l1') states.add((m.body, m.editedAt));
        }
      }, fireImmediately: true);
      final opened = <String>[];
      final sub = c.read(messageOpenerProvider).reopened.listen((m) {
        if (m.id == 'l1') opened.add(m.body);
      });
      addTearDown(sub.cancel);
      chat.deliver(
        Message(
          id: 'l1',
          conversationId: 'c1',
          senderId: 'bob',
          body: lockedBodyPlaceholder,
          createdAt: at(150),
          editedAt: at(160),
          ciphertext: ct('e1'),
          olmType: 1,
        ),
      );
      await until(() async => started == 3);
      expect(states.where((s) => s.$2 != null), isEmpty);
      expect(states.last.$1, 'first text');
      expect(c.read(openingMessagesProvider).map((m) => m.id), contains('l1'));
      gate.complete();
      await until(() async => body(c, 'l1') == 'edited text');
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(
        states.where((s) => s.$2 != null && s.$1 != 'edited text'),
        isEmpty,
      );
      expect(opened.where((b) => b == 'edited text'), hasLength(1));
      expect(
        c.read(messagesProvider).value?.where((m) => m.id == 'l1'),
        hasLength(1),
      );
      expect(c.read(openingMessagesProvider).any((m) => m.id == 'l1'), isFalse);
      expect(asks, 3);
    }, timeout: const Timeout(Duration(minutes: 2)));

    for (final switching in [true, false]) {
      test(
        'a row that already waited is read again, account switched $switching: no text for another account, none kept',
        () async {
          chat.history['c1'] = [locked('l1', t: 150)];
          lockedText('l1', 'secret of me');
          engineBusy = true;
          final c = mount();
          c.listen(messagesProvider, (_, _) {});
          await c.read(sessionControllerProvider.future);
          c.read(openConversationProvider.notifier).open('c1');
          await until(
            () async =>
                c.read(openingMessagesProvider).any((m) => m.id == 'l1'),
          );
          chat.holdLater = Completer<void>();
          final gate = Completer<void>();
          engine.during = (_) => gate.future;
          engineBusy = false;
          final before = engine.calls.length;
          final opener = c.read(messageOpenerProvider);
          final seen = <String?>[];
          final sub = opener.reopened.listen((m) => seen.add(m.body));
          addTearDown(sub.cancel);
          final reread = opener.open([locked('l1', t: 150)]);
          await until(() async => engine.calls.length > before);
          if (switching) {
            chat.history['c1'] = [];
            (c.read(sessionControllerProvider.notifier) as _SignedIn).become(
              const Allowed(Member(userId: 'you', displayName: 'You')),
            );
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          gate.complete();
          final result = await reread;
          seen.addAll(result.map((m) => m.body));
          await Future<void>.delayed(const Duration(seconds: 6));
          if (!switching) {
            expect(seen, contains('secret of me'));
            return;
          }
          expect(seen, isNot(contains('secret of me')));
          engine.during = null;
          final later = await c.read(messageOpenerProvider).open([
            locked('l1', t: 150),
          ]);
          await Future<void>.delayed(const Duration(seconds: 2));
          expect(later.single.body, isNot('secret of me'));
          expect(
            (await other.newest('c1', limit: 10)).map((m) => m.body),
            isNot(contains('secret of me')),
          );
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }

    for (final chatOpen in [true, false]) {
      test(
        'a first edit that fails to open (chat open $chatOpen): one bubble, same place, unread and order unchanged, later the new text once',
        () async {
          // 1.
          chat.openLive = true;
          chat.history['c1'] = [locked('l1', t: 150), locked('l2', t: 170)];
          lockedText('l1', 'first text');
          lockedText('l2', 'second text');

          // 2.
          chat.conversationsResult = Ok([
            Conversation(
              id: 'c2',
              other: Member(userId: 'al', displayName: 'Al'),
              lastMessageAt: at(500),
            ),
            Conversation(
              id: 'c1',
              other: Member(userId: 'bob', displayName: 'Bob'),
              lastMessageAt: at(170),
              unread: 2,
            ),
          ]);

          // 3.
          var failing = true;
          engine.answer[ct('e1')] = () => failing
              ? const Err(SessionStoreFailure())
              : Ok(encodeEnvelope(id: 'l1', text: 'edited text'));

          // 4.
          final c = mount();
          c.listen(messagesProvider, (_, _) {});
          c.listen(conversationListProvider, (_, _) {});
          await c.read(sessionControllerProvider.future);
          await c.read(conversationListProvider.future);

          // 5.
          if (chatOpen) {
            c.read(openConversationProvider.notifier).open('c1');
            await until(
              () async =>
                  body(c, 'l1') == 'first text' &&
                  body(c, 'l2') == 'second text',
            );
            chat.holdLater = Completer<void>();
          }

          // 6.
          final orders = <String>[];
          final unread = <int>[];
          c.listen(conversationListProvider, (_, s) {
            final v = s.value;
            if (v == null) return;
            orders.add(v.map((x) => x.id).join(','));
            unread.add(v.firstWhere((x) => x.id == 'c1').unread);
          }, fireImmediately: true);
          final startUnread = unread.first;

          // 7.
          final rows = <String>[];
          final texts = <(String, DateTime?)>[];
          c.listen(messagesProvider, (_, s) {
            final v = s.value;
            if (v == null || v.isEmpty) return;
            rows.add(v.map((m) => m.id).join(','));
            for (final m in v) {
              if (m.id == 'l1') texts.add((m.body, m.editedAt));
            }
          }, fireImmediately: true);

          // 8.
          chat.edit(
            Message(
              id: 'l1',
              conversationId: 'c1',
              senderId: 'bob',
              body: lockedBodyPlaceholder,
              createdAt: at(150),
              editedAt: at(160),
              ciphertext: ct('e1'),
              olmType: 1,
            ),
          );

          // 9.
          if (chatOpen) {
            await until(
              () async => engine.calls.any((x) => x.ciphertext == ct('e1')),
            );
          }
          await Future<void>.delayed(const Duration(seconds: 2));

          // 10.
          expect(orders.toSet(), {'c2,c1'});
          expect(unread.where((n) => n > startUnread), isEmpty);
          if (chatOpen) {
            expect(rows.toSet(), {'l1,l2'});
            expect(
              texts.where((t) => t.$1 == 'first text' && t.$2 != null),
              isEmpty,
            );
          }

          // 11.
          failing = false;
          if (!chatOpen) c.read(openConversationProvider.notifier).open('c1');
          await until(() async => body(c, 'l1') == 'edited text');
          await Future<void>.delayed(const Duration(seconds: 3));

          // 12.
          expect(rows.last, 'l1,l2');
          expect(
            rows.toSet().difference(chatOpen ? {'l1,l2'} : {'l1', 'l1,l2'}),
            isEmpty,
          );
          expect(orders.toSet(), {'c2,c1'});
          expect(unread.where((n) => n > startUnread), isEmpty);
          if (chatOpen) {
            var changes = 0;
            for (var i = 1; i < texts.length; i++) {
              if (texts[i].$1 == 'edited text' &&
                  texts[i - 1].$1 != 'edited text') {
                changes++;
              }
            }
            expect(changes, 1);
          }
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }

    for (final (road, switching) in [
      ('read', true),
      ('read', false),
      ('retry', true),
      ('retry', false),
    ]) {
      test(
        '$road road, account switched $switching: the old account text stays out of the new account chat',
        () async {
          chat.history['c1'] = [locked('l1', t: 150)];
          lockedText('l1', 'secret of me');
          final gate = Completer<void>();
          if (road == 'read') engine.during = (_) => gate.future;
          if (road == 'retry') engineBusy = true;
          final c = mount();
          c.listen(messagesProvider, (_, _) {});
          await c.read(sessionControllerProvider.future);
          c.read(openConversationProvider.notifier).open('c1');
          if (road == 'retry') {
            await until(
              () async =>
                  c.read(openingMessagesProvider).any((m) => m.id == 'l1'),
            );
            chat.holdLater = Completer<void>();
            engine.during = (_) => gate.future;
            engineBusy = false;
          }
          final before = road == 'retry' ? engine.calls.length : 0;
          await until(() async => engine.calls.length > before);
          final seen = <String?>[];
          if (switching) {
            chat.history['c1'] = [];
            chat.holdLater = null;
            (c.read(sessionControllerProvider.notifier) as _SignedIn).become(
              const Allowed(Member(userId: 'you', displayName: 'You')),
            );
            await Future<void>.delayed(const Duration(milliseconds: 200));
            c.read(openConversationProvider.notifier).open('c1');
          }
          c.listen(
            messagesProvider,
            (_, _) => seen.add(body(c, 'l1')),
            fireImmediately: true,
          );
          final sub = c
              .read(messageOpenerProvider)
              .reopened
              .listen((m) => seen.add(m.body));
          addTearDown(sub.cancel);
          gate.complete();
          await Future<void>.delayed(const Duration(seconds: 6));
          if (switching) {
            expect(
              seen,
              isNot(contains('secret of me')),
              reason: 'old account text reached the new account',
            );
          } else {
            expect(
              seen,
              contains('secret of me'),
              reason: 'control: the rig can see the text',
            );
          }
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  });

  group('screen', () {
    testWidgets(
      'T1: the bubble of a row shut while busy gets its text in the open chat and the newest bubble stays in place',
      (WidgetTester t) async {
        chat.history['c1'] = [
          plain('p1', t: 1, body: 'before'),
          plain('p2', t: 10, body: 'hidden hello'),
        ];
        final hold = chat.holdLater = Completer<void>();
        memory.busy = true;
        final c = await openScreen(t);
        expect(
          await hopUntil(t, () => chat.reads > 1 && shows('p2', opening)),
          isTrue,
          reason: 'fixture: shows Opening while busy',
        );
        final y = t.getBottomLeft(find.byKey(const ValueKey('message-p2'))).dy;
        memory.busy = false;
        hold.complete();
        await hopUntil(t, () => shows('p2', 'hidden hello'));
        expect(
          [shows('p2', 'hidden hello'), shows('p2', encrypted)],
          [true, false],
          reason: '[has its text, says Encrypted]',
        );
        expect(
          t.getBottomLeft(find.byKey(const ValueKey('message-p2'))).dy,
          closeTo(y, 1.0),
          reason: 'the list jumped',
        );
        await closeScreen(t, c);
      },
    );

    testWidgets(
      'T2: a locked row met while the store is busy says Opening, not Encrypted, and gets its text',
      (WidgetTester t) async {
        chat.history['c1'] = [locked('l1', t: 150)];
        engineBusy = true;
        lockedText('l1', 'locked hello');
        chat.holdLater = Completer<void>(); // no other read may open the row
        final c = await openScreen(t);
        expect(
          await hopUntil(
            t,
            () =>
                engine.calls.isNotEmpty &&
                (shows('l1', opening) || shows('l1', encrypted)),
          ),
          isTrue,
          reason: 'fixture: the bubble is up',
        );
        final said = [shows('l1', opening), shows('l1', encrypted)];
        engineBusy = false;
        await hopUntil(t, () => shows('l1', 'locked hello'), ms: 100);
        expect(
          [...said, shows('l1', 'locked hello')],
          [true, false, true],
          reason: '[Opening while busy, Encrypted while busy, text once free]',
        );
        await closeScreen(t, c);
      },
    );

    testWidgets(
      'T1 locked: a locked row judged by the read after the paint gets its text in the open chat, and the newest bubble stays in place',
      (WidgetTester t) async {
        chat.history['c1'] = [locked('p0', t: 149), locked('l1', t: 150)];
        engineBusy = true;
        lockedText('p0', 'before');
        lockedText('l1', 'locked hello');
        final hold = chat.holdLater = Completer<void>();
        final c = await openScreen(t);
        await hopUntil(t, () => chat.reads > 1 && shows('l1', opening));
        final y = t.getBottomLeft(find.byKey(const ValueKey('message-l1'))).dy;
        engineBusy = false;
        hold.complete();
        await hopUntil(t, () => shows('l1', 'locked hello'));
        expect(
          [
            shows('l1', 'locked hello'),
            shows('l1', encrypted),
            shows('l1', opening),
          ],
          [true, false, false],
        );
        expect(
          t.getBottomLeft(find.byKey(const ValueKey('message-l1'))).dy,
          closeTo(y, 1.0),
          reason: 'the list jumped',
        );
        await closeScreen(t, c);
      },
    );

    testWidgets(
      'a store that stays broken: the row keeps saying Opening, no crash, no fast retry loop',
      (WidgetTester t) async {
        chat.history['c1'] = [locked('l1', t: 150)];
        engineBusy = true;
        lockedText('l1', 'locked hello');
        chat.holdLater = Completer<void>();
        final c = await openScreen(t);
        expect(
          await hopUntil(
            t,
            () => engine.calls.isNotEmpty && shows('l1', opening),
          ),
          isTrue,
        );
        final before = engine.calls.length;
        for (var i = 0; i < 60; i++) {
          await hop(t, 1000);
        }
        final made = engine.calls.length - before;
        // ignore: avoid_print
        print('engine calls: $before at first, $made in the next minute');
        expect(shows('l1', opening), isTrue);
        expect(shows('l1', encrypted), isFalse);
        expect(t.takeException(), isNull);
        expect(made, lessThanOrEqualTo(20), reason: 'fast retries: $made');
        await closeScreen(t, c);
      },
    );

    testWidgets(
      'screen control: a free store shows an ordinary row and a locked row, a row with a wrong key stays Encrypted',
      (WidgetTester t) async {
        chat.history['c1'] = [
          plain('p1', t: 1, body: 'before'),
          locked('l1', t: 150),
          locked('bad', t: 151),
        ];
        lockedText('l1', 'locked hello');
        final c = await openScreen(t);
        expect(
          await hopUntil(
            t,
            () =>
                shows('p1', 'before') &&
                shows('l1', 'locked hello') &&
                shows('bad', encrypted),
          ),
          isTrue,
        );
        await hopUntil(t, () => false, tries: 100, ms: 100);
        expect(
          [
            shows('p1', 'before'),
            shows('l1', 'locked hello'),
            shows('bad', encrypted),
            shows('bad', opening),
          ],
          [true, true, true, false],
        );
        await closeScreen(t, c);
      },
    );

    testWidgets(
      'screen control: an ordinary chat shows its texts, nothing says it is opening or cannot be opened',
      (WidgetTester t) async {
        chat.history['c2'] = [
          Message(
            id: 'o1',
            conversationId: 'c2',
            senderId: 'bob',
            body: 'ordinary hello',
            createdAt: at(150),
          ),
        ];
        final c = await openScreen(t, 'c2');
        expect(await hopUntil(t, () => shows('o1', 'ordinary hello')), isTrue);
        await hopUntil(t, () => false, tries: 100, ms: 100);
        expect(
          [
            shows('o1', 'ordinary hello'),
            shows('o1', encrypted),
            shows('o1', opening),
          ],
          [true, false, false],
        );
        await closeScreen(t, c);
      },
    );
  });
}

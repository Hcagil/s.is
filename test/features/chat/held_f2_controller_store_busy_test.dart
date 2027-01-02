// ignore_for_file: library_private_types_in_public_api
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/fakes.dart';
import '../../support/opener_fakes.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness, at;
import 'held_question_store_busy_test.dart' hide main;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';

class _Keys implements PickleKeyStore {
  @override
  Future<List<int>> loadOrCreate() async => List<int>.filled(32, 7);
  @override
  Future<void> delete() async {}
}

late ScriptEngine engine;
late DriftMessageStore real;
late DriftSecurityCodeStore codes;
late BusyMemory memory;
late StoreHarness h;
late String key;

sql.Database lock() {
  final raw = sql.sqlite3.open(h.file.path);
  raw.execute('PRAGMA key = "x\'$key\'";');
  raw.select('SELECT count(*) FROM sqlite_master');
  raw.execute('BEGIN EXCLUSIVE');
  return raw;
}

late List<Message> all;
late _Repo chat;
String who = 'me';
late StoreHarness h2;
late DriftMessageStore other;
late _Session session;

class _Repo extends ChatFake {
  _Repo() : super(self: 'me');
  bool off = false;
  List<Message>? landing; // answer for the anchor [landingAnchor], not opened
  String? landingAnchor;
  Future<List<Message>> Function(List<Message>)? opened;
  Future<Result<List<Message>>> _o(Result<List<Message>> r) async =>
      r is Ok<List<Message>> ? Ok(await opened!(r.value)) : r;
  @override
  Future<Result<List<Message>>> messages(String id) async =>
      off ? const Err(NetworkFailure('offline')) : _o(await super.messages(id));
  @override
  Future<Result<List<Message>>> messagesAround(
    String conversationId,
    Message anchor,
  ) async => off
      ? const Err(NetworkFailure('offline'))
      : anchor.id == landingAnchor
      ? Ok(landing!)
      : _o(await super.messagesAround(conversationId, anchor));
}

class _Session extends SessionController {
  void become(SessionState s) => state = AsyncData(s);
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'me', displayName: 'Me'));
}

void registerSetUp() => setUp(() async {
  h = await StoreHarness.create();
  key = await h.newKey();
  real = h.open(owner: 'me', key: key);
  addTearDown(real.close);
  engine = ScriptEngine();
  codes = DriftSecurityCodeStore(
    store: real,
    sessions: OlmKeyEngine(),
    pickleKey: _Keys(),
  );
  memory = BusyMemory(codes, lock);
  all = [for (var i = 0; i < 150; i++) plain('h$i', t: i, body: 'row $i')];
  chat = _Repo();
  who = 'me';
  h2 = await StoreHarness.create();
  other = h2.open(owner: 'other', key: await h2.newKey());
  addTearDown(other.close);
  chat.history['c1'] = [...all];
});

Future<void> prepare({required bool private}) async {
  final waiting = [20, 60, 130, if (private) 145];
  if (private) await codes.markHeld('c1', at(140));
  final o = StoreMessageOpener(
    me: () => 'me',
    engine: () => engine,
    store: () => real,
    peerKey: FakePeerKeys().call,
    memory: () => memory,
  );
  memory.busy = true;
  final page = [...all];
  for (final i in waiting) {
    page[i] = (await o.open([all[i]])).single;
    expect(page[i].body, lockedBodyPlaceholder);
  }
  o.dispose();
  await memory.free();
  await real.reconcilePage('c1', page, asked: <String>{}, reachedStart: true);
  await real.close();
  real = h.open(owner: 'me', key: key);
  addTearDown(real.close);
  codes = DriftSecurityCodeStore(
    store: real,
    sessions: OlmKeyEngine(),
    pickleKey: _Keys(),
  );
  memory = BusyMemory(codes, lock);
}

ProviderContainer app() {
  late final ProviderContainer c;
  c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(),
      chatRepositoryProvider.overrideWithValue(chat),
      presenceRepositoryProvider.overrideWithValue(PresenceFake()),
      sessionControllerProvider.overrideWith(() => session = _Session()),
      messageStoreProvider.overrideWith((ref) {
        ref.watch(currentUserIdProvider);
        return who == 'me' ? real : other;
      }),
      messageOpenerProvider.overrideWith((ref) {
        final o = StoreMessageOpener(
          me: () => who,
          engine: () => engine,
          store: () => who == 'me' ? real : other,
          peerKey: FakePeerKeys().call,
          memory: () => memory,
        );
        ref.onDispose(o.dispose);
        return o;
      }),
    ],
  );
  chat.opened = (rows) => c.read(messageOpenerProvider).open(rows);
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(currentUserIdProvider, (_, _) {});
  c.listen(messagesProvider, (_, _) {});
  c.listen(olderLoadingProvider, (_, _) {});
  return c;
}

Future<void> openChat(ProviderContainer c) async {
  await c.read(sessionControllerProvider.future);
  c.read(openConversationProvider.notifier).open('c1');
  await c.read(messagesProvider.future);
}

String? body(ProviderContainer c, String id) =>
    c.read(messagesProvider).value?.where((m) => m.id == id).firstOrNull?.body;

final timeout = Timeout(Duration(minutes: 3));

void main() {
  registerSetUp();
  extraTests();
  for (final private in [false, true]) {
    final name = private ? 'private chat' : 'ordinary chat';
    test(
      'rows waiting at the restart are shown, newest page and older, $name',
      timeout: timeout,
      () async {
        await prepare(private: private);
        final c = app();
        await openChat(c);
        await until(() async => body(c, 'h130') == 'row 130');
        await c.read(messagesProvider.notifier).loadOlder();
        await until(() async => body(c, 'h60') == 'row 60');
        await c.read(messagesProvider.notifier).loadOlder();
        await until(() async => body(c, 'h20') == 'row 20');
        if (private) expect(body(c, 'h145'), lockedBodyPlaceholder);
        await until(
          () async => (await real.newest(
            'c1',
            limit: 500,
          )).any((m) => m.id == 'h20' && m.body == 'row 20'),
        );
      },
    );

    test(
      'a jump to a waiting message shows it, $name',
      timeout: timeout,
      () async {
        await prepare(private: private);
        final c = app();
        await openChat(c);
        await c.read(messagesProvider.notifier).jumpToAround(all[20]);
        await until(() async => body(c, 'h20') == 'row 20');
      },
    );

    test('offline first, then online, $name', timeout: timeout, () async {
      await prepare(private: private);
      chat.off = true;
      final c = app();
      await openChat(c);
      await c.read(messagesProvider.notifier).loadOlder();
      expect(body(c, 'h60'), lockedBodyPlaceholder);
      chat.off = false;
      c.read(openConversationProvider.notifier).open('c2');
      await c.read(messagesProvider.future);
      await openChat(c);
      await c.read(messagesProvider.notifier).loadOlder();
      await until(() async => body(c, 'h60') == 'row 60');
    });
  }
}

void extraTests() {
  int arounds() => chat.calls.where((x) => x.startsWith('around:')).length;
  Message? row(ProviderContainer c, String id) =>
      c.read(messagesProvider).value?.where((m) => m.id == id).firstOrNull;

  test(
    'a jump while the answer for a waiting row is on its way: the row is still shown',
    timeout: timeout,
    () async {
      await prepare(private: false);
      final c = app();
      await openChat(c);
      await until(() async => chat.hasLiveListener('c1'));
      chat.confirmSubscription();
      await Future<void>.delayed(
        const Duration(seconds: 3),
      ); // let the live reload pass
      final hold = chat.holdAround();
      final f = c.read(messagesProvider.notifier).loadOlder();
      await until(() async => arounds() > 0);
      await until(() async => body(c, 'h60') != null);
      expect(
        body(c, 'h60'),
        lockedBodyPlaceholder,
        reason: 'setup: on screen, still waiting',
      );
      final asked = arounds();
      final jumpHold = chat.holdAround(); // the jump's own request stays open
      final jump = c.read(messagesProvider.notifier).jumpToAround(all[20]);
      await until(() async => arounds() > asked);
      hold.complete();
      await until(() async => body(c, 'h60') == 'row 60');
      jumpHold.complete();
      await jump;
      await f;
    },
  );

  test(
    'a jump lands while the answer for a waiting row is on its way: the row still gets its text',
    timeout: timeout,
    () async {
      await prepare(private: false);
      final c = app();
      await openChat(c);
      await until(() async => chat.hasLiveListener('c1'));
      chat.confirmSubscription();
      await Future<void>.delayed(
        const Duration(seconds: 3),
      ); // let the live reload pass
      final hold = chat.holdAround();
      final f = c.read(messagesProvider.notifier).loadOlder();
      await until(() async => arounds() > 0);
      await until(() async => body(c, 'h60') != null);
      chat.landing = [
        for (final m in await real.newest('c1', limit: 500))
          if (!m.createdAt.isAfter(all[70].createdAt)) m,
      ];
      chat.landingAnchor = 'h20';
      await c.read(messagesProvider.notifier).jumpToAround(all[20]);
      expect(body(c, 'h149'), isNull, reason: 'setup: the jump has landed');
      expect(
        body(c, 'h60'),
        lockedBodyPlaceholder,
        reason: 'setup: still waiting',
      );
      hold.complete();
      await f;
      await until(() async => body(c, 'h60') == 'row 60');
    },
  );

  test('a jump to a waiting message shows it', timeout: timeout, () async {
    await prepare(private: false);
    final c = app();
    await openChat(c);
    expect(body(c, 'h20'), isNull);
    await c.read(messagesProvider.notifier).jumpToAround(all[20]);
    await until(() async => body(c, 'h20') == 'row 20');
  });

  test(
    'server answers without the row: asking ends',
    timeout: timeout,
    () async {
      await prepare(private: false);
      final c = app();
      await openChat(c);
      chat.messagesAroundResult = const Ok([]);
      await c.read(messagesProvider.notifier).loadOlder();
      await Future<void>.delayed(const Duration(seconds: 3));
      final n = arounds();
      expect(n, inInclusiveRange(1, 3));
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(arounds(), n);
    },
  );

  test(
    'deleted for everyone while the server is asked',
    timeout: timeout,
    () async {
      await prepare(private: false);
      final c = app();
      await openChat(c);
      await until(() async => chat.hasLiveListener('c1'));
      chat.confirmSubscription();
      await Future<void>.delayed(const Duration(seconds: 3));
      final hold = chat.holdAround();
      final f = c.read(messagesProvider.notifier).loadOlder();
      await until(() async => arounds() > 0);
      expect(
        row(c, 'h60'),
        isNotNull,
        reason: 'setup: the waiting row is on screen',
      );
      chat.deliver(
        Message(
          id: 'h60',
          conversationId: 'c1',
          senderId: 'bob',
          body: '',
          createdAt: at(60),
          deletion: MessageDeletion.placeholder,
          deletedBy: 'bob',
        ),
      );
      await until(
        () async => (await real.newest('c1', limit: 500)).any(
          (m) => m.id == 'h60' && m.deletion == MessageDeletion.placeholder,
        ),
      );
      hold.complete();
      await f;
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(
        row(c, 'h60')?.deletion,
        anyOf(isNull, MessageDeletion.placeholder),
      );
      expect(
        (await real.newest(
          'c1',
          limit: 500,
        )).firstWhere((m) => m.id == 'h60').deletion,
        MessageDeletion.placeholder,
      );
      expect(row(c, 'h60')?.body, isNot('row 60'));
    },
  );

  test('edited while the server is asked', timeout: timeout, () async {
    await prepare(private: false);
    final c = app();
    await openChat(c);
    await until(() async => chat.hasLiveListener('c1'));
    chat.confirmSubscription();
    await Future<void>.delayed(const Duration(seconds: 3));
    final hold = chat.holdAround();
    final f = c.read(messagesProvider.notifier).loadOlder();
    await until(() async => arounds() > 0);
    expect(
      row(c, 'h60'),
      isNotNull,
      reason: 'setup: the waiting row is on screen',
    );
    chat.deliver(
      Message(
        id: 'h60',
        conversationId: 'c1',
        senderId: 'bob',
        body: 'new words',
        createdAt: at(60),
        editedAt: at(200),
      ),
    );
    await until(
      () async => (await real.newest(
        'c1',
        limit: 500,
      )).any((m) => m.id == 'h60' && m.body == 'new words'),
    );
    hold.complete();
    await f;
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(row(c, 'h60')?.body, anyOf('new words', isNull));
    expect(
      (await real.newest(
        'c1',
        limit: 500,
      )).firstWhere((m) => m.id == 'h60').body,
      'new words',
    );
  });

  test(
    'the account changes while the server is asked',
    timeout: timeout,
    () async {
      await prepare(private: false);
      final c = app();
      await openChat(c);
      final hold = chat.holdAround();
      final f = c.read(messagesProvider.notifier).loadOlder();
      await until(() async => arounds() > 0);
      chat.history['c1'] = [];
      who = 'other';
      session.become(
        const Allowed(Member(userId: 'other', displayName: 'Other')),
      );
      hold.complete();
      await f;
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(
        (await other.newest(
          'c1',
          limit: 500,
        )).where((m) => m.body.startsWith('row ')),
        isEmpty,
      );
      expect(
        (c.read(messagesProvider).value ?? const <Message>[]).where(
          (m) => m.body == 'row 60',
        ),
        isEmpty,
      );
    },
  );
}

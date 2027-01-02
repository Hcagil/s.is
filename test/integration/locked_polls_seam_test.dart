@Tags(['integration'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages, the server client logs through it
import 'package:logging/logging.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/data/supabase_auth_repository.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/locked_polls_controller.dart';
import 'package:sis/features/chat/application/locked_votes.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/store/drift_ballot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_encrypted_message_repository.dart';
import 'package:sis/features/chat/data/supabase_locked_vote_repository.dart';
import 'package:sis/features/chat/data/supabase_poll_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/data/drift_group_engine.dart';
import 'package:sis/features/crypto/data/drift_olm_pickle_store.dart';
import 'package:sis/features/crypto/data/drift_session_engine.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';
import 'package:sis/features/crypto/data/supabase_group_key_server.dart';
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/drift_stores.dart';
import '../support/fakes.dart';
import '../support/key_directory_fakes.dart';
import '../support/reach.dart';
import '../support/service_key.dart';
import '../support/video_fakes.dart';

/// Locked polls between two real phones over the real server: ana asks, both
/// vote, change, retract, ana closes, and both see the same, live and after a
/// restart; then the same in a group of three. REAL: screen controllers, locker, Olm, stores, database, Realtime.
/// FAKE: notifications and presence.
///
/// The question and every answer carry [mark]. It must be in no request, no
/// table and no log.
const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);

/// The container of the local database, for the dump at the end.
const _db = String.fromEnvironment(
  'SUPABASE_TEST_DB',
  defaultValue: 'supabase_db_s.is',
);

/// New each run, so what other runs left cannot match.
final mark = 'QZPOLL${Random.secure().nextInt(1 << 32)}QZ';

/// Everything a phone sent, byte for byte.
class Wire extends http.BaseClient {
  final _inner = http.Client();
  final sent = BytesBuilder();
  bool down = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (down) throw const SocketException('down');
    sent.add(utf8.encode('\n${request.method} ${request.url}\n'));
    final body = await request.finalize().toBytes();
    sent.add(body);
    final copy = http.StreamedRequest(request.method, request.url)
      ..headers.addAll(request.headers)
      ..contentLength = body.length;
    copy.sink.add(body);
    copy.sink.close().ignore();
    return _inner.send(copy);
  }
}

/// A phone: its sign-in, its files and the app running on it.
class Phone {
  Phone._(this.client, this.wire, this.dir);

  final SupabaseClient client;
  final Wire wire;
  final Directory dir;
  late DriftMessageStore store;
  late ProviderContainer c;

  String get id => client.auth.currentUser!.id;

  static Future<Phone> make(String email) async {
    await setLocalTestPassword(_url, email, localTestPassword);
    final wire = Wire();
    final client = SupabaseClient(
      _url,
      _key,
      httpClient: wire,
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    try {
      await client.auth.signInWithPassword(
        email: email,
        password: localTestPassword,
      );
    } on AuthException {
      await client.auth.signUp(email: email, password: localTestPassword);
    }
    expect(await client.rpc('activate_session'), isTrue);
    final phone = Phone._(
      client,
      wire,
      await Directory.systemTemp.createTemp('lpo-'),
    );
    final olm = OlmKeyEngine();
    final account = await olm.create()
      ..generateOneTimeKeys(5)
      ..generateFallbackKey();
    final keys = SupabaseKeyDirectory(client);
    _ok(
      await keys.publish(
        identityKey: account.identityKey,
        signingKey: account.signingKey,
        deviceSignature: account.sign(
          deviceStatement(phone.id, account.identityKey, account.signingKey),
        ),
        oneTimeKeys: account.unpublishedOneTimeKeys,
        fallbackKey: account.unpublishedFallbackKey,
      ),
    );
    _ok(await keys.setLockLevel(myLockLevel));
    account.markPublished();
    await phone.launch(first: account.pickle(FakePickleKeys.key));
    return phone;
  }

  /// Starts the app over what is on the phone.
  Future<void> launch({String? first}) async {
    store = driftStore(id, dir, 'cd' * 32);
    if (first != null) {
      expect(await DriftOlmPickleStore(store).save(first), isTrue);
    }
    final olm = OlmKeyEngine();
    final queue = DriftSendQueueStore(store);
    c = ProviderContainer(
      overrides: [
        ...videoOverrides(store: queue),
        queuedCiphertextsProvider.overrideWithValue(queue),
        messageStoreProvider.overrideWithValue(store),
        chatRepositoryProvider.overrideWith(
          (ref) => SupabaseChatRepository(
            client,
            opener: ref.read(messageOpenerProvider),
          ),
        ),
        pollRepositoryProvider.overrideWithValue(
          SupabasePollRepository(client),
        ),
        lockedVoteRepositoryProvider.overrideWithValue(
          SupabaseLockedVoteRepository(client),
        ),
        ballotStoreProvider.overrideWithValue(DriftBallotStore(store)),
        presenceRepositoryProvider.overrideWithValue(PresenceFake()),
        pushSourceProvider.overrideWithValue(PushSourceFake()),
        // The chat list asks it before it believes an empty answer.
        authRepositoryProvider.overrideWithValue(
          SupabaseAuthRepository(
            client,
            GoogleSignIn.instance,
            googleWebClientId: '',
          ),
        ),
        sessionControllerProvider.overrideWith(
          () => DrivenSession(Allowed(Member(userId: id, displayName: 'lpo'))),
        ),
        keyEngineProvider.overrideWithValue(olm),
        keyDirectoryProvider.overrideWithValue(SupabaseKeyDirectory(client)),
        sessionEngineProvider.overrideWithValue(
          DriftSessionEngine(
            store: store,
            keys: olm,
            sessions: olm,
            pickleKey: FakePickleKeys(),
          ),
        ),
        groupEngineProvider.overrideWithValue(
          DriftGroupEngine(
            store: store,
            accounts: olm,
            pickleKey: FakePickleKeys(),
          ),
        ),
        groupKeyServerProvider.overrideWithValue(
          SupabaseGroupKeyServer(client),
        ),
        encryptedMessageRepositoryProvider.overrideWithValue(
          SupabaseEncryptedMessageRepository(client),
        ),
      ],
    );
    c.listen(sessionControllerProvider, (_, _) {});
    c.listen(currentUserIdProvider, (_, _) {});
    c.listen(conversationListProvider, (_, _) {});
    c.listen(groupKeysListenerProvider, (_, _) {});
    await c.read(sessionControllerProvider.future);
    await c.read(storeSyncProvider).run();
  }

  Future<void> quit() async {
    c.dispose();
    await store.close();
  }

  Future<void> restart() async {
    await quit();
    await launch();
  }

  /// Opens [chat] on the screen.
  Future<void> open(String chat) async {
    c.read(openConversationProvider.notifier).open(chat);
    c.listen(messagesProvider, (_, _) {});
    c.listen(pollsProvider, (_, _) {});
    c.listen(lockedPollsProvider(chat), (_, _) {});
    await c.read(messagesProvider.future);
    // Let the joins land.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
  }

  Message? message(String id) =>
      c.read(messagesProvider).value?.where((m) => m.id == id).firstOrNull;

  Poll? poll(String id) => switch (message(id)) {
    final m? => c.read(pollActionsProvider).of(m),
    null => null,
  };

  Future<Result<void>> vote(String id, Set<int> choice) => c
      .read(pollActionsProvider)
      .vote(message(id)!, {for (final i in choice) '$id:$i'});

  /// Asks the open chat; returns the poll's message id.
  Future<String> ask({bool multiple = false}) async {
    _ok(
      await c
          .read(messagesProvider.notifier)
          .sendPoll(
            PollDraft(
              question: '$mark lunch?',
              options: ['$mark pizza', '$mark soup', '$mark fish'],
              multiple: multiple,
              anonymous: false,
            ),
          ),
    );
    return c.read(messagesProvider).requireValue.last.id;
  }
}

T _ok<T>(Result<T> r) => switch (r) {
  Ok(:final value) => value,
  Err(:final failure) => fail('$failure'),
};

Future<void> until(bool Function() ok, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 12));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

String look(Poll? p) => p == null
    ? 'none'
    : '${[for (final o in p.options) o.votes].join(' ')} of ${p.voters}'
          '${p.closed ? ' closed' : ''}';

String mine(Poll? p) => [
  for (final o in p!.options)
    if (p.mine.contains(o.id)) o.id.split(':').last,
].join();

/// The server's row says nothing of a poll: the phone must, or it would offer to edit, copy or forward it.
void asAPoll(Message? m) =>
    expect((m?.poll, m?.lockedPoll != null), (true, true));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Phone ana, ben, cem, dan;
  late String chat;
  final said = StringBuffer();
  final began = DateTime.now().toUtc();

  setUpAll(() async {
    debugPrint = (String? line, {int? wrapWidth}) => said.writeln(line);
    Logger.root
      ..level = Level.ALL
      ..onRecord.listen((r) => said.writeln('$r ${r.object} ${r.error}'));
    ana = await Phone.make('lpo-ana@mail.test');
    ben = await Phone.make('lpo-ben@mail.test');
    cem = await Phone.make('lpo-cem@mail.test');
    dan = await Phone.make('lpo-dan@mail.test');
    final repo = SupabaseChatRepository(ana.client);
    var r = await repo.startDirectConversation(ben.id);
    if (r is Err) {
      await findTag(ana.client, await tagOf(ben.client), id: ben.id);
      r = await repo.startDirectConversation(ben.id);
    }
    chat = _ok(r);
  });
  tearDownAll(() async {
    for (final p in [ana, ben, cem, dan]) {
      await p.quit();
      await p.client.dispose();
      await p.dir.delete(recursive: true);
    }
  });

  Future<void> on(List<Phone> phones, String id, String result) async {
    for (final p in phones) {
      await until(
        () => look(p.poll(id)) == result,
        '${p.client.auth.currentUser!.email}: $result',
      );
    }
  }

  Future<void> both(String id, String result) => on([ana, ben], id, result);

  test('ask, vote, change, retract, close: both see the same, live and after '
      'a restart', () async {
    await ana.open(chat);
    await ben.open(chat);
    final id = await ana.ask(multiple: true);
    await until(() => ben.poll(id) != null, 'ben gets the poll');
    expect(ben.poll(id)!.question, '$mark lunch?');
    expect(ben.poll(id)!.options[2].text, '$mark fish');
    expect(ben.poll(id)!.multiple, isTrue);
    asAPoll(ben.message(id));

    // The server does not even know that it is a poll.
    final row = await ben.client
        .from('messages')
        .select()
        .eq('id', id)
        .single();
    expect(row['poll'], isFalse);
    expect(row['body'], '🔒 Encrypted message');
    expect(await ben.client.from('polls').select().eq('message_id', id), []);

    _ok(await ben.vote(id, {0, 1}));
    await both(id, '1 1 0 of 1');
    _ok(await ana.vote(id, {1}));
    await both(id, '1 2 0 of 2');
    _ok(await ben.vote(id, {2}));
    await both(id, '0 1 1 of 2');
    _ok(await ben.vote(id, {}));
    await both(id, '0 1 0 of 1');
    _ok(await ben.vote(id, {1, 2}));
    await both(id, '0 2 1 of 2');

    await ana.restart();
    await ben.restart();
    await ana.open(chat);
    await ben.open(chat);
    await both(id, '0 2 1 of 2');
    expect((mine(ana.poll(id)), mine(ben.poll(id))), ('1', '12'));
    asAPoll(ana.message(id));
    asAPoll(ben.message(id));

    _ok(await ana.c.read(pollActionsProvider).close(ana.message(id)!));
    await both(id, '0 2 1 of 2 closed');
    expect(
      ((await ben.vote(id, {0})) as Err<void>).failure,
      isA<PollClosedFailure>(),
    );

    // One row each, all of one kind and one length.
    final rows = await ben.client
        .from('locked_poll_votes')
        .select()
        .eq('message_id', id);
    expect(rows, hasLength(2));
    expect(
      {for (final r in rows) (r['ciphertext'] as String).length},
      {(rows.first['ciphertext'] as String).length},
    );

    // Nobody can be reached: everything is on the phones.
    for (final p in [ana, ben]) {
      await p.quit();
      p.wire.down = true;
      await p.launch();
      final kept = (await p.store.newest(chat)).firstWhere((m) => m.id == id);
      asAPoll(kept);
      p.c.listen(lockedPollsProvider(chat), (_, _) {});
      await until(
        () =>
            look(p.c.read(pollActionsProvider).of(kept)) == '0 2 1 of 2 closed',
        'offline',
      );
      p.wire.down = false;
      await p.restart();
    }
  });

  test('a vote reaches a phone whose chat is not open, and one cast offline '
      'is taken back', () async {
    await ana.open(chat);
    await ben.open(chat);
    final id = await ana.ask();
    await until(() => ben.poll(id) != null, 'ben gets the poll');
    await ana.restart(); // the chat list only
    _ok(await ben.vote(id, {0}));
    await ana.c.read(storeSyncProvider).run();
    final end = DateTime.now().add(const Duration(seconds: 10));
    while ((await DriftBallotStore(ana.store).ofMessage(id)).isEmpty) {
      if (DateTime.now().isAfter(end)) fail('the vote was not taken in');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    ben.wire.down = true;
    expect(await ben.vote(id, {2}), isA<Err<void>>());
    ben.wire.down = false;
    expect(look(ben.poll(id)), '1 0 0 of 1');
    await ana.open(chat);
    await both(id, '1 0 0 of 1');
  });

  test('deleted for everyone: the votes are gone everywhere', () async {
    await ana.open(chat);
    await ben.open(chat);
    final id = await ana.ask();
    await until(() => ben.poll(id) != null, 'ben gets the poll');
    _ok(await ben.vote(id, {0}));
    await both(id, '1 0 0 of 1');
    _ok(
      await ana.c
          .read(messagesProvider.notifier)
          .deleteForEveryone(ana.message(id)!),
    );
    await until(
      () => ben.message(id)?.lockedPoll == null,
      'ben sees it deleted',
    );
    expect(
      await ben.client.from('locked_poll_votes').select().eq('message_id', id),
      isEmpty,
    );
    for (final p in [ana, ben]) {
      final end = DateTime.now().add(const Duration(seconds: 5));
      while ((await DriftBallotStore(p.store).ofMessage(id)).isNotEmpty) {
        if (DateTime.now().isAfter(end)) fail('a vote stayed on a phone');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
  });

  test('an older app is sent neither a poll nor a vote', () async {
    await ana.open(chat);
    await ben.open(chat);
    final id = await ana.ask();
    await until(() => ben.poll(id) != null, 'ben gets the poll');
    final keys = SupabaseKeyDirectory(ben.client);
    _ok(await keys.setLockLevel(1));
    addTearDown(() => keys.setLockLevel(myLockLevel));
    final count = ana.c.read(messagesProvider).requireValue.length;
    final asked = await ana.c
        .read(messagesProvider.notifier)
        .sendPoll(
          PollDraft(
            question: '$mark again?',
            options: ['$mark yes', '$mark no'],
            multiple: false,
            anonymous: false,
          ),
        );
    expect((asked as Err<void>).failure, isA<PeerAppOldFailure>());
    expect(ana.c.read(messagesProvider).requireValue, hasLength(count));
    final voted = await ana.vote(id, {0});
    expect((voted as Err<void>).failure, isA<PeerAppOldFailure>());
    expect(look(ana.poll(id)), '0 0 0 of 0');
    expect(
      await ana.client.from('locked_poll_votes').select().eq('message_id', id),
      isEmpty,
    );
  });

  test('a group: everybody\'s vote counts, live and after a restart, and the '
      'closing gives everybody one result', () async {
    await findByTag(ana.client, [ben.client, cem.client, dan.client]);
    final group = await ana.client.rpc(
      'start_group_conversation',
      params: {
        'title': 'Lunch',
        'members': [ben.id, cem.id],
      },
    ) as String;
    final three = [ana, ben, cem];
    for (final p in three) {
      await p.restart();
      await p.open(group);
    }
    final id = await ana.ask(multiple: true);
    for (final p in [ben, cem]) {
      await until(() => p.poll(id) != null, 'the group gets the poll');
    }
    final row = await ben.client
        .from('messages')
        .select()
        .eq('id', id)
        .single();
    expect((row['poll'], row['olm_type']), (false, 2));

    _ok(await ben.vote(id, {0, 1}));
    await on(three, id, '1 1 0 of 1');
    _ok(await cem.vote(id, {1}));
    await on(three, id, '1 2 0 of 2');
    _ok(await ana.vote(id, {2}));
    await on(three, id, '1 2 1 of 3');
    _ok(await cem.vote(id, {}));
    await on(three, id, '1 1 1 of 2');
    _ok(await cem.vote(id, {0}));
    await on(three, id, '2 1 1 of 3');
    expect(
      {for (final v in cem.poll(id)!.votes!) '${v.userId}${v.optionId}'},
      {'${ben.id}$id:0', '${ben.id}$id:1', '${ana.id}$id:2', '${cem.id}$id:0'},
    );

    for (final p in three) {
      await p.restart();
      await p.open(group);
    }
    await on(three, id, '2 1 1 of 3');
    expect([for (final p in three) mine(p.poll(id))], ['2', '01', '0']);

    // cem leaves: ben's next vote needs a new key, which cem does not get.
    await ana.client.rpc(
      'remove_member',
      params: {'conversation': group, 'member': cem.id},
    );
    _ok(await ben.vote(id, {1}));
    await on([ana, ben], id, '1 1 1 of 3');

    _ok(await ana.c.read(pollActionsProvider).close(ana.message(id)!));
    await on([ana, ben], id, '1 1 1 of 3 closed');
    expect(
      ((await ben.vote(id, {0})) as Err<void>).failure,
      isA<PollClosedFailure>(),
    );
    for (final p in [ana, ben]) {
      await p.restart();
      await p.open(group);
    }
    await on([ana, ben], id, '1 1 1 of 3 closed');

    final rows = await ben.client
        .from('locked_poll_votes')
        .select()
        .eq('message_id', id);
    expect({for (final r in rows) r['olm_type']}, {2});
  });

  test('the words are in no request, no table and no log', () async {
    for (final p in [ana, ben, cem]) {
      final sent = latin1.decode(p.wire.sent.toBytes());
      expect(sent, contains('set_poll_vote_encrypted'));
      expect(sent, isNot(contains(mark)));
    }
    expect('$said', contains(chat), reason: 'the log of this run');
    expect('$said', isNot(contains(mark)));

    // What the server holds of this run, read past every rule.
    final service = SupabaseClient(_url, serviceKey());
    addTearDown(service.dispose);
    final held = <Object>[
      for (final table in ['messages', 'locked_poll_votes', 'polls'])
        ...await service.from(table).select().eq('conversation_id', chat),
    ];
    expect('$held', contains(chat));
    expect('$held', isNot(contains(mark)));

    Future<String> docker(List<String> args) async {
      final r = await Process.run(
        'docker',
        args,
        stdoutEncoding: latin1,
        stderrEncoding: latin1,
      );
      expect(r.exitCode, 0, reason: args.first);
      return '${r.stdout}${r.stderr}';
    }

    // Inside the test container of CI there is no docker: the rows above are the check there.
    final String names;
    try {
      names = await docker(['ps', '--format', '{{.Names}}']);
    } on ProcessException {
      return;
    }
    if (!names.split('\n').contains(_db)) return;
    final dump = await docker(['exec', _db, 'pg_dump', '-U', 'postgres']);
    expect(dump, contains('COPY public.locked_poll_votes'));
    expect(dump, contains(chat), reason: 'the dump holds this run');
    expect(dump, isNot(contains(mark)));
    var dbLog = '';
    final project = _db.substring('supabase_db_'.length);
    for (final name in names.split('\n').where((n) => n.endsWith(project))) {
      final log = await docker([
        'logs',
        '--since',
        began.toIso8601String(),
        name,
      ]);
      expect(log, isNot(contains(mark)), reason: name);
      if (name == _db) dbLog = log;
    }
    expect(dbLog, isNotEmpty);
  });
}

// A message that waits without internet is still sent when its chat is
// deleted (owner Q-M-00809): the real local server and the real on-phone store.
// Every case prints, when it fails, each write with the server's answer and
// where the message is now.
@Tags(['integration'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';

import '../support/reach.dart';
import '../support/service_key.dart';
import '../support/waiting_delete_app.dart';
import '../support/fakes.dart';
import '../support/drift_stores.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _password = 'int-pw';

Future<SupabaseClient> _signedIn(String email) async {
  final client = SupabaseClient(
    _url,
    _key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  try {
    await client.auth.signInWithPassword(email: email, password: _password);
  } on AuthException {
    await client.auth.signUp(email: email, password: _password);
  }
  expect(await client.rpc('activate_session'), isTrue);
  return client;
}

T _ok<T>(Result<T> r, [String what = '']) {
  if (r case Err(:final failure)) fail('$what refused: ${failure.message}');
  return (r as Ok<T>).value;
}

String _nonce() => DateTime.now().microsecondsSinceEpoch.toString();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late SupabaseClient ash, bea, service;
  String idOf(SupabaseClient c) => c.auth.currentUser!.id;

  setUpAll(() async {
    ash = await _signedIn('es-ana@mail.test');
    bea = await _signedIn('es-ben@mail.test');
    service = SupabaseClient(_url, serviceKey());
    for (final c in [ash, bea]) {
      await c
          .from('profiles')
          .update({'onboarding_done': true})
          .eq('user_id', idOf(c));
    }
    try {
      await findByTag(ash, [bea]);
    } on PostgrestException catch (e) {
      if (e.code != 'RLMT1') rethrow;
    }
    // bea publishes keys, so that a text to her can be locked.
    final dir = await Directory.systemTemp.createTemp('wm-bea-');
    final store = driftStore(idOf(bea), dir, 'cd' * 32);
    await lockedPhone(bea, store);
    await store.close();
    await dir.delete(recursive: true);
  });

  tearDownAll(() async {
    for (final c in [ash, bea, service]) {
      await c.dispose();
    }
  });

  /// Every message of the chat before the case starts.
  var before = <String>{};

  Future<Set<String>> allIds(String conv) async => {
    for (final r
        in await service
            .from('messages')
            .select('id')
            .eq('conversation_id', conv))
      r['id'] as String,
  };

  Future<String> direct(SupabaseClient a, SupabaseClient b) async {
    Future<String> start() async => _ok(
      await SupabaseChatRepository(a).startDirectConversation(idOf(b)),
      'start 1:1',
    );
    // A brand-new chat: one that has held a locked text refuses plain ones.
    await service.from('conversations').delete().eq('id', await start());
    final id = await start();
    for (final c in [a, b]) {
      _ok(
        await SupabaseChatRepository(c).send(
          id: randomMessageId(),
          conversationId: id,
          body: 'dc ${_nonce()}',
        ),
        'send',
      );
    }
    before = await allIds(id);
    return id;
  }

  /// New messages on the server; a locked text has no readable body there.
  Future<int> arrived(String conv) async =>
      (await allIds(conv)).difference(before).length;

  Future<bool> hidden(String conv) async =>
      (await service
              .from('chat_hides')
              .select()
              .eq('conversation_id', conv)
              .eq('user_id', idOf(ash)))
          .isNotEmpty;

  Future<List<String>> readByAsh(String conv) async => [
    for (final r
        in await ash
            .from('messages')
            .select('body')
            .eq('conversation_id', conv)
            .order('created_at', ascending: true))
      r['body'] as String,
  ];

  Future<void> wait(Future<bool> Function() done, int seconds) async {
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    while (!await done()) {
      if (DateTime.now().isAfter(deadline)) return;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  Future<void> expectSentOnce(
    WaitingDeleteApp app,
    String conv,
    String body,
  ) async {
    await wait(() async => await arrived(conv) > 0, 40);
    await Future<void>.delayed(const Duration(seconds: 6));
    final t = await app.trace(conv);
    expect(
      await arrived(conv),
      1,
      reason: 'the waiting message was not sent exactly once\n$t',
    );
    expect(app.waiting(conv), isEmpty, reason: t);
    expect(app.draft(conv), isEmpty, reason: t);
  }

  Future<void> expectShows(
    WaitingDeleteApp app,
    String conv,
    List<String> bodies,
  ) async {
    app.open(conv);
    await wait(() async => app.shown().length == bodies.length, 20);
    // This rig cannot open its own locked text again; it counts as the new one.
    final shown = [
      for (final b in app.shown())
        b == '🔒 Encrypted message' ? bodies.last : b,
    ];
    expect(shown, bodies, reason: await app.trace(conv));
    expect(await readByAsh(conv), hasLength(bodies.length));
  }

  Future<void> expectDeleted(String conv) async {
    await wait(() => hidden(conv), 25);
    expect(
      await hidden(conv),
      isTrue,
      reason: 'rig: the delete never reached the server',
    );
  }

  /// What the person sends: a text, or a photo with the words as its caption.
  void add(SendQueueController queue, String kind, String conv, String body) =>
      kind == 'photo'
      ? queue.enqueuePhotos(conv, [pickedPng()], body: body)
      : queue.enqueue(conv, body: body);

  for (final kind in ['text', 'locked text', 'photo']) {
    test(
      '$kind: control, no delete, only the message waits: sent once',
      () async {
        final conv = await direct(ash, bea);
        final old = await readByAsh(conv);
        final app = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
        );
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.sendsOnline = false;
          add(q, kind, conv, body);
        });
        app.door.sendsOnline = true;
        await expectSentOnce(app, conv, body);
        await expectShows(app, conv, [...old, body]);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('$kind: control, no delete, no internet at all: sent once', () async {
      final conv = await direct(ash, bea);
      final old = await readByAsh(conv);
      final app = await WaitingDeleteApp.start(
        ash,
        locked: kind == 'locked text',
      );
      final body = 'wm-${_nonce()}';
      await app.write(conv, (q) {
        app.door.online = false;
        add(q, kind, conv, body);
      });
      app.door.online = true;
      await expectSentOnce(app, conv, body);
      await expectShows(app, conv, [...old, body]);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test(
      '$kind: the delete reaches the server first, then the waiting message is sent once',
      () async {
        final conv = await direct(ash, bea);
        final app = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
        );
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.sendsOnline = false;
          add(q, kind, conv, body);
        });
        app.delete.start([app.row(conv)]);
        await expectDeleted(conv);
        await Future<void>.delayed(const Duration(seconds: 1));
        app.door.sendsOnline = true;
        await expectSentOnce(app, conv, body);
        await expectShows(app, conv, [body]);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      '$kind: internet is back right after the delete is confirmed, as on the phone: sent once',
      () async {
        final conv = await direct(ash, bea);
        final app = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
        );
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.online = false;
          add(q, kind, conv, body);
        });
        app.delete.start([app.row(conv)]);
        await Future<void>.delayed(const Duration(seconds: 1));
        app.door.online = true;
        await expectDeleted(conv);
        await expectSentOnce(app, conv, body);
        await expectShows(app, conv, [body]);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      '$kind: the message may leave while the delete is on its way: sent once, the chat shows only it',
      () async {
        final conv = await direct(ash, bea);
        final app = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
        );
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.sendsOnline = false;
          add(q, kind, conv, body);
        });
        final gate = Completer<void>();
        app.door.holdHide = gate.future;
        app.delete.start([app.row(conv)]);
        await Future<void>.delayed(const Duration(seconds: 7));
        app.door.sendsOnline = true;
        await wait(() async => await arrived(conv) > 0, 12);
        gate.complete();
        await expectDeleted(conv);
        await expectSentOnce(app, conv, body);
        await expectShows(app, conv, [body]);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      '$kind: no internet: the delete is refused, then the waiting message is sent once',
      () async {
        final conv = await direct(ash, bea);
        final old = await readByAsh(conv);
        final app = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
        );
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.online = false;
          add(q, kind, conv, body);
        });
        app.delete.start([app.row(conv)]);
        await until(
          () => app.state.failure != null,
          'the delete to be refused',
          seconds: 60,
        );
        app.door.online = true;
        await expectSentOnce(app, conv, body);
        await expectShows(app, conv, [...old, body]);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}

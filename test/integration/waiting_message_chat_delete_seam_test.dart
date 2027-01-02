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

import 'package:sis/features/crypto/data/drift_security_code_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/crypto/data/olm_key_engine.dart';

import '../support/key_directory_fakes.dart';

import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';

import 'package:sis/features/chat/application/chat_controllers.dart';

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

/// A seeded person (supabase/seed.sql). Made through the admin API first, so
/// that only one request counts against the sign-in limit.
Future<SupabaseClient> _newPerson(String email) async {
  await ensureUninvitedUser(_url, email, _password);
  final client = await _signedIn(email);
  await client
      .from('profiles')
      .update({'onboarding_done': true})
      .eq('user_id', client.auth.currentUser!.id);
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

  final people = <SupabaseClient>[];
  var pairNo = 0, peerNo = 0;

  /// Two new people: the server limits key claims per caller and per target.
  Future<void> freshPair() async {
    pairNo++;
    ash = await _newPerson('wm-ash$pairNo@mail.test');
    bea = await _newPerson('wm-bea$pairNo@mail.test');
    people.addAll([ash, bea]);
    await findByTag(ash, [bea]);
    // bea publishes keys, so that a text to her can be locked.
    final dir = await Directory.systemTemp.createTemp('wm-bea-');
    final store = driftStore(idOf(bea), dir, 'cd' * 32);
    await lockedPhone(bea, store);
    await store.close();
    await dir.delete(recursive: true);
  }

  setUpAll(() async {
    service = SupabaseClient(_url, serviceKey());
    await freshPair();
  });

  tearDownAll(() async {
    for (final c in [...people, service]) {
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

  // Owner Q-M-00809: sent before the delete reached the server, so the chat stays gone.
  Future<void> expectStaysGone(WaitingDeleteApp app, String conv) async {
    await wait(() => hidden(conv), 25);
    expect(
      await hidden(conv),
      isTrue,
      reason: 'rig: the delete never reached the server',
    );
    await app.c.read(conversationListProvider.notifier).refresh();
    expect(app.lists(conv), isFalse, reason: await app.trace(conv));
    expect(await readByAsh(conv), isEmpty, reason: await app.trace(conv));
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

  for (final (kind, deleted) in [
    ('text', true),
    ('locked text', true),
    ('locked text', false),
  ]) {
    test(
      '$kind: the app is killed ${deleted ? 'between the delete and the send' : 'before the send (control, no delete)'}: sent once after the next start',
      timeout: const Timeout(Duration(minutes: 3)),
      () async {
        if (kind == 'locked text') await freshPair();
        final conv = await direct(ash, bea);
        final app = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
        );
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.online = false;
          q.enqueue(conv, body: body);
        });
        if (deleted) {
          app.door.sendsOnline = false;
          app.door.onlyDeleteAndSends = true;
          app.door.online = true;
          app.delete.start([app.row(conv)]);
          await expectDeleted(conv);
        }
        expect(
          await arrived(conv),
          0,
          reason: 'rig: nothing may leave before the kill',
        );
        // The phone writes the waiting list a moment later: let it reach the disk.
        await wait(
          () async => (await DriftSendQueueStore(
            app.c.read(messageStoreProvider) as DriftMessageStore,
          ).load(idOf(ash))).any((r) => r.body == body),
          10,
        );
        await app.kill();
        final next = await WaitingDeleteApp.start(
          ash,
          locked: kind == 'locked text',
          restartOf: app,
        );
        await expectSentOnce(next, conv, body);
      },
    );
  }

  for (final cause in [
    'he left the group',
    'the group is deleted',
    'the other member is gone',
  ]) {
    test(
      'control, $cause: the waiting locked text of the deleted chat is refused, nothing in plain',
      () async {
        await freshPair();
        final conv = cause == 'the other member is gone'
            ? await direct(ash, bea)
            : _ok(
                await SupabaseChatRepository(ash).startGroupConversation(
                  title: 'wm ${_nonce()}',
                  memberIds: [idOf(bea)],
                ),
              );
        for (final c in [ash, bea]) {
          _ok(
            await SupabaseChatRepository(c).send(
              id: randomMessageId(),
              conversationId: conv,
              body: 'dc ${_nonce()}',
            ),
          );
        }
        before = await allIds(conv);
        final app = await WaitingDeleteApp.start(ash, locked: true);
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.online = false;
          q.enqueue(conv, body: body);
        });
        if (cause == 'he left the group') {
          _ok(await SupabaseChatRepository(ash).leaveGroup(conv));
        } else if (cause == 'the group is deleted') {
          await service.from('conversations').delete().eq('id', conv);
        } else {
          await service
              .from('conversation_members')
              .delete()
              .eq('conversation_id', conv)
              .eq('user_id', idOf(bea));
        }
        app.delete.start([app.row(conv)]);
        await Future<void>.delayed(const Duration(seconds: 1));
        // Only what can really leave: tries before this were stopped at the door.
        app.door.bodies.clear();
        app.door.online = true;
        await wait(
          () async =>
              app.waiting(conv).isEmpty &&
              (app.state.failure != null || await hidden(conv)),
          40,
        );
        await Future<void>.delayed(const Duration(seconds: 6));
        // Today's words on the screen: a refused delete (left or deleted group)
        // keeps them; an accepted delete (the other member is gone) leaves none.
        expect(
          app.c.read(draftsProvider.notifier).consumeFailure(conv)?.message,
          cause == 'the other member is gone'
              ? null
              : "You don't have permission to do that.",
          reason: 'the words on the screen changed',
        );
        if (cause == 'the group is deleted') {
          expect(
            app.draft(conv),
            body,
            reason: 'the typed text is not in the message box',
          );
        }
        expect(app.waiting(conv), isEmpty, reason: await app.trace(conv));
        expect(await arrived(conv), 0, reason: 'sent although refused');
        expect(
          app.door.carried(body),
          isFalse,
          reason: 'the text left the phone in plain\n${await app.trace(conv)}',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  for (final (unreachable, restart) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    test(
      '${unreachable ? 'never in plain: chat deleted, the key server cannot be reached' : 'never in plain: chat deleted, the server says the other has no keys'}${restart ? ', after the app was killed and started again' : ''}',
      () async {
        await freshPair();
        final peerEmail = 'wm-peer${++peerNo}@mail.test';
        var peer = bea;
        if (!unreachable) {
          peer = await _newPerson(peerEmail);
          addTearDown(peer.dispose);
          await findByTag(ash, [peer]);
          final dir = await Directory.systemTemp.createTemp('wm-cat-');
          final store = driftStore(idOf(peer), dir, 'cd' * 32);
          await lockedPhone(peer, store);
          await store.close();
          await dir.delete(recursive: true);
        }
        final conv = await direct(ash, peer);
        var app = await WaitingDeleteApp.start(ash, locked: true);
        Future<DateTime?> mark() => DriftSecurityCodeStore(
          store: app.c.read(messageStoreProvider) as DriftMessageStore,
          sessions: OlmKeyEngine(),
          pickleKey: FakePickleKeys(),
        ).heldSince(conv);
        app.open(conv);
        await wait(() async => app.shown().isNotEmpty, 40);
        app.c
            .read(sendQueueProvider.notifier)
            .enqueue(conv, body: 'first-${_nonce()}');
        await wait(() async => await arrived(conv) == 1, 40);
        await wait(() async => await mark() != null, 10);
        expect(await mark(), isNotNull, reason: 'setup: private mark');
        before = await allIds(conv);
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.online = false;
          q.enqueue(conv, body: body);
        });
        app.door.sendsOnline = false;
        app.door.onlyDeleteAndSends = true;
        app.door.online = true;
        app.delete.start([app.row(conv)]);
        await expectDeleted(conv);
        if (!unreachable) {
          await _signedIn(peerEmail);
          app.door.onlyDeleteAndSends = false;
        }
        if (restart) {
          await wait(
            () async => (await DriftSendQueueStore(
              app.c.read(messageStoreProvider) as DriftMessageStore,
            ).load(idOf(ash))).any((r) => r.body == body),
            10,
          );
          await app.kill();
          expect(
            app.door.carried(body),
            isFalse,
            reason: 'left in plain before the kill',
          );
          app = await WaitingDeleteApp.start(ash, locked: true, restartOf: app);
        }
        app.door.sendsOnline = true;
        await Future<void>.delayed(const Duration(seconds: 20));
        expect(
          app.door.carried(body),
          isFalse,
          reason: 'left in plain ${await app.trace(conv)}',
        );
        expect(await arrived(conv), 0, reason: await app.trace(conv));
        expect(
          await mark(),
          isNotNull,
          reason: 'the delete erased the private mark',
        );
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  for (final deleted in [true, false]) {
    test(
      deleted
          ? 'never in plain: chat deleted, no private mark, the other has no keys'
          : 'control, chat still listed, no private mark, the other has no keys: sent in plain as today',
      () async {
        await freshPair();
        final peer = await _newPerson('wm-peer${++peerNo}@mail.test');
        addTearDown(peer.dispose);
        await findByTag(ash, [peer]);
        final conv = await direct(ash, peer);
        final app = await WaitingDeleteApp.start(ash, locked: true);
        final body = 'wm-${_nonce()}';
        await app.write(conv, (q) {
          app.door.online = false;
          q.enqueue(conv, body: body);
        });
        if (deleted) {
          app.door.sendsOnline = false;
          app.door.onlyDeleteAndSends = true;
          app.door.online = true;
          app.delete.start([app.row(conv)]);
          await expectDeleted(conv);
          app.door.onlyDeleteAndSends = false;
          app.door.sendsOnline = true;
          await Future<void>.delayed(const Duration(seconds: 20));
          expect(
            app.door.carried(body),
            isFalse,
            reason: 'left in plain ${await app.trace(conv)}',
          );
          expect(await arrived(conv), 0, reason: await app.trace(conv));
        } else {
          app.door.online = true;
          await expectSentOnce(app, conv, body);
          expect(app.door.carried(body), isTrue, reason: await app.trace(conv));
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  for (final kind in ['text', 'locked text', 'photo']) {
    test(
      '$kind: control, no delete, only the message waits: sent once',
      () async {
        if (kind == 'locked text') await freshPair();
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
      if (kind == 'locked text') await freshPair();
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
        if (kind == 'locked text') await freshPair();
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
        if (kind == 'locked text') await freshPair();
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
        // Locked: the send and the delete race; only the new message, or the chat stays gone (Q-M-00809)
        if (kind == 'locked text') {
          await app.c.read(conversationListProvider.notifier).refresh();
          if (app.lists(conv)) {
            await expectShows(app, conv, [body]);
          } else {
            await expectStaysGone(app, conv);
          }
        } else {
          await expectStaysGone(app, conv);
        }
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      '$kind: the message leaves while the delete is on its way: sent once, the chat stays gone (owner Q-M-00809)',
      () async {
        if (kind == 'locked text') await freshPair();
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
        await expectStaysGone(app, conv);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test(
      '$kind: no internet: the delete is refused, then the waiting message is sent once',
      () async {
        if (kind == 'locked text') await freshPair();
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

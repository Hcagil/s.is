// The answer to a send or an edit counts only if it names the chat it was made
// in. Real repositories over a recording server: what the phone really sends.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_chat_file_repository.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/data/supabase_encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/crypto/application/key_directory_controller.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/encrypted_send_fakes.dart';
import '../../support/fakes.dart';
import '../../support/key_directory_fakes.dart';
import '../../support/memory_send_queue_store.dart';
import '../../support/opener_fakes.dart' show FakePeerKeys, ScriptEngine;
import '../../support/security_code_fakes.dart';
import '../../support/video_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness;

const _me = Member(userId: 'u1', displayName: 'Maya');
const _bob = Member(userId: 'u2', displayName: 'Bob');

String _b64(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

/// A signed-in session built at run time (no token literal in the source).
String _session() => jsonEncode({
  'access_token': [
    _b64({'alg': 'none'}),
    _b64({'sub': _me.userId, 'exp': 4102444800, 'aud': 'authenticated'}),
    'x',
  ].join('.'),
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at': 4102444800,
  'refresh_token': 'r',
  'user': {
    'id': _me.userId,
    'aud': 'authenticated',
    'app_metadata': <String, Object?>{},
    'user_metadata': <String, Object?>{},
    'created_at': '2026-01-01T00:00:00Z',
  },
});

typedef _Req = ({String method, String path, Map<String, Object?> body});

/// The server. Every written row it answers with names [answerChat].
class _Server {
  /// The chat the answer to a send or an edit names.
  String answerChat = 'c1';
  final log = <_Req>[];

  /// What a list read of messages returns.
  List<Map<String, Object?>> history = [];

  /// The writes of messages: inserts, updates and message RPCs.
  List<_Req> get writes => [
    for (final r in log)
      if (r.method != 'GET' &&
          (r.path.endsWith('/messages') ||
              (r.path.contains('/rpc/') && r.path.contains('message'))))
        r,
  ];

  Map<String, Object?> row(Map<String, Object?> asked) => {
    'id': asked['id'] ?? asked['p_id'] ?? asked['message'] ?? 'm1',
    'conversation_id': answerChat,
    'sender_id': _me.userId,
    'body': asked['body'] ?? 'x',
    'created_at': '2026-11-06T10:00:00Z',
    'ciphertext': asked['ciphertext'] ?? asked['p_ciphertext'],
    'olm_type': asked['olm_type'] ?? asked['p_olm_type'],
    for (final k in const [
      'attachment_path',
      'attachment_name',
      'attachment_mime',
      'attachment_size',
    ])
      if (asked[k] != null) k: asked[k],
  };

  Future<http.Response> _handle(http.Request req) async {
    Object? sent;
    try {
      sent = jsonDecode(req.body);
    } on Object {
      sent = null; // an upload, or no body
    }
    final body = switch (sent) {
      final Map<String, Object?> m => m,
      [final Map<String, Object?> m] => m,
      _ => <String, Object?>{},
    };
    final path = req.url.path;
    log.add((method: req.method, path: path, body: body));
    final one = (req.headers['Accept'] ?? '').contains('vnd.pgrst.object');
    if (one && req.method == 'GET' && history.isEmpty) {
      return http.Response(
        jsonEncode({'code': 'PGRST116', 'message': 'no rows'}),
        406,
        request: req,
        headers: {'content-type': 'application/json'},
      );
    }
    Object? answer = <Object?>[];
    if (path.contains('/storage/')) {
      answer = {'Key': 'k', 'Id': 'i'};
    } else if (path.endsWith('/messages')) {
      if (req.method == 'GET') {
        answer = history;
      } else {
        final r = row(body);
        answer = one ? r : [r];
      }
    } else if (path.contains('/rpc/') && path.contains('message')) {
      answer = row(body);
    }
    return http.Response(
      jsonEncode(answer),
      req.method == 'POST' ? 201 : 200,
      request: req,
      headers: {'content-type': 'application/json'},
    );
  }

  Future<SupabaseClient> client() async {
    final c = SupabaseClient(
      'http://supabase.test',
      'publishable-key',
      httpClient: MockClient(_handle),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await c.auth.recoverSession(_session());
    expect(c.auth.currentUser?.id, _me.userId);
    return c;
  }
}

/// The chat list and live streams are the fake's (no socket in a test); the
/// message reads and writes are the real repository's (it is final).
class _Chat extends ChatFake {
  _Chat(this.real) : super(self: _me.userId) {
    conversationsResult = const Ok([
      Conversation(id: 'c1', other: _bob),
      Conversation(id: 'g1', title: 'Hikers', other: _bob),
    ]);
  }

  final SupabaseChatRepository real;

  @override
  Future<Result<List<Message>>> messages(String conversationId) =>
      real.messages(conversationId);

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) => real.send(
    id: id,
    conversationId: conversationId,
    body: body,
    replyTo: replyTo,
    preview: preview,
  );

  @override
  Future<Result<Message>> editMessage(Message message, String body) =>
      real.editMessage(message, body);
}

class _SignedIn extends SessionController {
  @override
  Future<SessionState> build() async => const Allowed(_me);
}

ClaimedKeys _keys({String otk = ''}) => ClaimedKeys(
  identityKey: 'idk-bob',
  signingKey: 'sign-idk-bob',
  deviceSignature: 'sig-idk-bob',
  oneTimeKey: otk,
  isFallback: false,
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 300));

typedef _App = ({
  ProviderContainer c,
  _Server server,
  Future<List<Message>> Function(String chat) stored,
});

/// The app: the real message controller over both real repositories and a
/// real message store. c1 is a locked private chat with our message m1
/// ('old'); g1 is a plain group. c1 is open.
Future<_App> _app() async {
  final server = _Server();
  final h = await StoreHarness.create();
  final store = h.open(owner: _me.userId, key: await h.newKey());
  addTearDown(store.close);
  final client = await server.client();
  final opener = StoreMessageOpener(
    me: () => _me.userId,
    engine: () => ScriptEngine(),
    store: () => store,
    peerKey: FakePeerKeys().call,
    memory: () => FakeSecurityCodeStore(),
  );
  addTearDown(opener.dispose);
  final at = DateTime.now().subtract(const Duration(minutes: 5)).toUtc();
  await store.upsertAll([
    Message(
      id: 'm1',
      conversationId: 'c1',
      senderId: _me.userId,
      body: 'old',
      createdAt: at,
    ),
  ]);
  server.history = [
    {
      'id': 'm1',
      'conversation_id': 'c1',
      'sender_id': _me.userId,
      'body': lockedBodyPlaceholder,
      'created_at': at.toIso8601String(),
      'ciphertext': 'Y3Q=',
      'olm_type': 1,
    },
  ];
  final queue = MemorySendQueueStore();
  final log = <String>[];
  final dir = FakeKeyDirectory(log)
    ..identityAnswer = Ok(_keys())
    ..claimAnswer = Ok(_keys(otk: 'otk-1'));
  final c = ProviderContainer.test(
    overrides: [
      ...videoOverrides(store: queue),
      chatRepositoryProvider.overrideWithValue(
        _Chat(SupabaseChatRepository(client, opener: opener)),
      ),
      messageStoreProvider.overrideWithValue(store),
      presenceRepositoryProvider.overrideWithValue(PresenceFake()),
      attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
      pushSourceProvider.overrideWithValue(PushSourceFake()),
      sessionControllerProvider.overrideWith(_SignedIn.new),
      keyDirectoryProvider.overrideWithValue(dir),
      keyEngineProvider.overrideWithValue(FakeEngine(log)),
      queuedCiphertextsProvider.overrideWithValue(queue),
      sessionEngineProvider.overrideWithValue(
        FakeSessionEngine(queue: queue)..sessions['u2'] = {'idk-bob'},
      ),
      encryptedMessageRepositoryProvider.overrideWithValue(
        SupabaseEncryptedMessageRepository(client),
      ),
    ],
  );
  c.listen(sessionControllerProvider, (_, _) {});
  c.listen(currentUserIdProvider, (_, _) {});
  c.listen(sendQueueProvider, (_, _) {});
  await _settle();
  c.read(openConversationProvider.notifier).open('c1');
  c.listen(messagesProvider, (_, _) {});
  await _settle();
  return (c: c, server: server, stored: (String id) => store.newest(id));
}

Message? _shownM1(ProviderContainer c) =>
    (c.read(messagesProvider).value ?? const <Message>[])
        .where((m) => m.id == 'm1')
        .firstOrNull;

typedef _Data = ({
  _Server server,
  SupabaseChatRepository chat,
  SupabaseChatFileRepository files,
  SupabaseEncryptedMessageRepository enc,
});

/// The real data layer alone, over the recording server.
Future<_Data> _data() async {
  final server = _Server();
  final client = await server.client();
  return (
    server: server,
    chat: SupabaseChatRepository(client, cache: AttachmentCacheFake()),
    files: SupabaseChatFileRepository(client),
    enc: SupabaseEncryptedMessageRepository(client),
  );
}

PickedFile _file() {
  final dir = Directory.systemTemp.createTempSync('fa-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final f = File('${dir.path}/note.txt')
    ..writeAsBytesSync(List<int>.filled(200, 7));
  return PickedFile(
    id: 'f1',
    path: f.path,
    name: 'note.txt',
    mime: 'text/plain',
    size: 200,
  );
}

void main() {
  test('b1: a locked edit answered with a group fails and the old text stays in its own chat', () async {
    final app = await _app();
    expect(_shownM1(app.c)?.body, 'old');
    app.server.answerChat = 'g1';
    final r = await app.c
        .read(messagesProvider.notifier)
        .editMessage(_shownM1(app.c)!, 'changed');
    await _settle();
    expect(
      app.server.writes.single.path.endsWith('/rpc/edit_message_encrypted'),
      isTrue,
    );
    expect(r, isA<Err<Message>>());
    expect(_shownM1(app.c)?.body, 'old');
    expect(_shownM1(app.c)?.conversationId, 'c1');
    expect((await app.stored('g1')).isEmpty, isTrue);
    expect((await app.stored('c1')).single.body, 'old');
  });

  test('b2: after a locked edit answered with a group, a second edit goes out locked', () async {
    final app = await _app();
    final original = _shownM1(app.c)!;
    app.server.answerChat = 'g1';
    await app.c
        .read(messagesProvider.notifier)
        .editMessage(original, 'changed');
    await _settle();
    app.server.answerChat = 'c1';
    app.server.log.clear();
    await app.c
        .read(messagesProvider.notifier)
        .editMessage(_shownM1(app.c) ?? original, 'again');
    await _settle();
    final w = app.server.writes.single;
    expect(w.path.endsWith('/rpc/edit_message_encrypted'), isTrue);
    expect(w.body['p_ciphertext'], isNotNull);
    expect(w.body.values, isNot(contains('again')));
  });

  test(
    'd1: control, an honest locked edit succeeds and shows the new text',
    () async {
      final app = await _app();
      final r = await app.c
          .read(messagesProvider.notifier)
          .editMessage(_shownM1(app.c)!, 'changed');
      await _settle();
      expect(r, isA<Ok<Message>>());
      expect(
        app.server.writes.single.path.endsWith('/rpc/edit_message_encrypted'),
        isTrue,
      );
      expect(_shownM1(app.c)?.body, 'changed');
    },
  );

  test('p3: an edit of a shown message carrying another chat label still goes out locked, because the open chat c1 is private', () async {
    final app = await _app();
    final shown = _shownM1(app.c)!;
    final copy = Message(
      id: shown.id,
      conversationId: 'g1',
      senderId: shown.senderId,
      body: shown.body,
      createdAt: shown.createdAt,
    );
    app.server.log.clear();
    await app.c.read(messagesProvider.notifier).editMessage(copy, 'changed');
    await _settle();
    final w = app.server.writes.single;
    expect(w.path.endsWith('/rpc/edit_message_encrypted'), isTrue);
    expect(w.body['p_ciphertext'], isNotNull);
    expect(w.body.values, isNot(contains('changed')));
  });

  test('a: a locked send answered with a group is an error, stays locked, and can be asked again by its id', () async {
    final d = await _data();
    Future<Result<Message>> send() => d.enc.send(
      id: 'm2',
      conversationId: 'c1',
      ciphertext: 'Y3Q=',
      olmType: 1,
    );
    d.server.answerChat = 'g1';
    expect(await send(), isA<Err<Message>>());
    expect(d.server.writes.single.body['ciphertext'], 'Y3Q=');
    d.server.answerChat = 'c1';
    d.server.log.clear();
    final again = await send();
    expect(again, isA<Ok<Message>>());
    expect((again as Ok<Message>).value.conversationId, 'c1');
    expect(d.server.writes.single.body['id'], 'm2');
    expect(d.server.writes.single.body['ciphertext'], 'Y3Q=');
  });

  final cases = <(String, Future<Result<Message>> Function(_Data d))>[
    (
      'plain send',
      (d) => d.chat.send(id: 'm3', conversationId: 'g1', body: 'hi'),
    ),
    (
      'plain edit',
      (d) => d.chat.editMessage(
        Message(
          id: 'm4',
          conversationId: 'g1',
          senderId: 'u1',
          body: 'old',
          createdAt: DateTime.now(),
        ),
        'new',
      ),
    ),
    (
      'file',
      (d) => http.runWithClient(
        () => d.files.send('g1', _file()),
        () => MockClient(d.server._handle),
      ),
    ),
  ];

  for (final (name, call) in cases) {
    test('c: $name answered with another chat is an error', () async {
      final d = await _data();
      d.server.answerChat = 'g2';
      final r = await call(d);
      expect(d.server.writes, isNotEmpty);
      expect(r, isA<Err<Message>>(), reason: '$r');
    });

    test('d: control, $name with an honest answer is ok', () async {
      final d = await _data();
      d.server.answerChat = 'g1';
      final r = await call(d);
      expect(
        r,
        isA<Ok<Message>>(),
        reason:
            '${d.server.log.map((e) => '${e.method} ${e.path}').toList()} $r',
      );
      expect((r as Ok<Message>).value.conversationId, 'g1');
    });
  }
}

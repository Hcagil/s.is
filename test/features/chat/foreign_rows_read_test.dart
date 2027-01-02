// The foreign rows read test: a read made for one chat returns only rows of that chat.
// The server is hostile: it answers EVERY request with the same three rows, whatever was asked.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/data/supabase_chat_pin_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import 'data/store/store_harness.dart' show StoreHarness;

const _me = '00000000-0000-4000-8000-000000000001';

String _b64(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

/// A signed‑in session built at run time (no token literal in the source).
String _session() => jsonEncode({
  'access_token': [
    _b64({'alg': 'none'}),
    _b64({'sub': _me, 'exp': 4102444800, 'aud': 'authenticated'}),
    'x',
  ].join('.'),
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at': 4102444800,
  'refresh_token': 'r',
  'user': {
    'id': _me,
    'aud': 'authenticated',
    'app_metadata': <String, Object?>{},
    'user_metadata': <String, Object?>{},
    'created_at': '2026-01-01T00:00:00Z',
  },
});

Map<String, Object?> _row({
  required String id,
  required String conversationId,
  required String body,
  required DateTime createdAt,
}) => {
  'id': id,
  'conversation_id': conversationId,
  'sender_id': _me,
  'body': body,
  'created_at': createdAt.toUtc().toIso8601String(),
  'ciphertext': null,
  'olm_type': null,
  // The photo list keeps photos only.
  'attachment_path': '$conversationId/$id.jpg',
};

http.Response _json(http.BaseRequest req, int code, Object body) =>
    http.Response(
      jsonEncode(body),
      code,
      request: req,
      headers: {'content-type': 'application/json'},
    );

void main() {
  late SupabaseClient client;
  late SupabaseChatRepository repo;

  setUp(() async {
    final h = await StoreHarness.create();
    final store = h.open(owner: _me, key: await h.newKey());
    addTearDown(store.close);
    final opener = StoreMessageOpener(
      me: () => _me,
      engine: () => ScriptEngine(),
      store: () => store,
      peerKey: FakePeerKeys().call,
      memory: () => FakeSecurityCodeStore(),
    );
    addTearDown(opener.dispose);
    client = SupabaseClient(
      'http://supabase.test',
      'publishable-key',
      httpClient: MockClient((req) async {
        final isObject = (req.headers['Accept'] ?? '').contains(
          'vnd.pgrst.object',
        );
        final hasId = req.url.queryParameters['id'] != null;
        if (isObject || hasId) {
          final obj = _row(
            id: 'f1',
            conversationId: 'c2',
            body: 'foreign',
            createdAt: DateTime.utc(2026, 11, 6, 10, 1, 0),
          );
          return _json(req, 200, isObject ? obj : [obj]);
        }
        // Hostile server: always returns the same three rows.
        final rows = [
          _row(
            id: 'a1',
            conversationId: 'c1',
            body: 'honest one',
            createdAt: DateTime.utc(2026, 11, 6, 10, 0, 0),
          ),
          _row(
            id: 'f1',
            conversationId: 'c2',
            body: 'foreign',
            createdAt: DateTime.utc(2026, 11, 6, 10, 1, 0),
          ),
          _row(
            id: 'a2',
            conversationId: 'c1',
            body: 'honest two',
            createdAt: DateTime.utc(2026, 11, 6, 10, 2, 0),
          ),
        ];
        return _json(req, 200, rows);
      }),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.recoverSession(_session());
    expect(client.auth.currentUser?.id, _me);
    repo = SupabaseChatRepository(client, opener: opener);
  });

  final lists = <(String, Future<Result<List<Message>>> Function())>[
    ('messages', () => repo.messages('c1')),
    (
      'messagesAround',
      () => repo.messagesAround(
        'c1',
        Message(
          id: 'a1',
          conversationId: 'c1',
          senderId: _me,
          body: 'honest one',
          createdAt: DateTime.utc(2026, 11, 6, 10, 0, 0),
        ),
      ),
    ),
    (
      'messagesBefore',
      () => repo.messagesBefore('c1', DateTime.utc(2026, 11, 7)),
    ),
    ('sharedMedia', () => repo.sharedMedia('c1')),
    ('sharedLinks', () => repo.sharedLinks('c1')),
    ('search', () => repo.search('honest', conversationId: 'c1')),
  ];

  for (final (name, call) in lists) {
    test('$name: only honest rows returned', () async {
      final r = await call();
      expect(r, isA<Ok<List<Message>>>());
      final ids = (r as Ok<List<Message>>).value.map((m) => m.id).toSet();
      expect(ids, {'a1', 'a2'});
    });
  }

  test('search without conversationId: all rows returned', () async {
    final r = await repo.search('honest');
    expect(r, isA<Ok<List<Message>>>());
    final ids = (r as Ok<List<Message>>).value.map((m) => m.id).toSet();
    expect(ids, {'a1', 'f1', 'a2'});
  });

  test('pinnedMessage: a row of another chat is not returned', () async {
    final r = await SupabaseChatPinRepository(client).pinnedMessage('c1', 'f1');
    expect(r is Ok<Message?> && r.value?.conversationId == 'c2', isFalse);
  });
}

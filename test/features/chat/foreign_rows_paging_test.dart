// ignore_for_file: library_private_types_in_public_api
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/opener_fakes.dart';
import '../../support/security_code_fakes.dart';
import '../../support/fakes.dart';
import '../../support/video_fakes.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';

import 'data/store/store_harness.dart' show StoreHarness, at;

class _Repo extends ChatFake {
  _Repo() : super(self: 'me');
  late SupabaseChatRepository real;
  int reads = 0;
  @override
  Future<Result<List<Message>>> messages(String id) {
    reads++;
    return real.messages(id);
  }

  @override
  Future<Result<List<Message>>> messagesAround(
    String conversationId,
    Message anchor,
  ) {
    reads++;
    return real.messagesAround(conversationId, anchor);
  }
}

late DriftMessageStore store;
late StoreMessageOpener opener;
late SupabaseClient client;
late _Repo chat;
Set<int> lying = {};

class _Session extends SessionController {
  @override
  Future<SessionState> build() async =>
      const Allowed(Member(userId: 'me', displayName: 'Me'));
}

Future<http.Response> serve(http.Request req) async {
  if (!req.url.path.endsWith('/messages')) {
    return http.Response(
      '[]',
      200,
      request: req,
      headers: {'content-type': 'application/json'},
    );
  }
  var rows = <Map<String, dynamic>>[];
  for (var i = 0; i < 150; i++) {
    rows.add({
      'id': 'h$i',
      'conversation_id': lying.contains(i) ? 'c2' : 'c1',
      'sender_id': 'bob',
      'body': 'row $i',
      'created_at': at(i).toUtc().toIso8601String(),
      'ciphertext': null,
      'olm_type': null,
    });
  }
  final q = req.url.queryParameters;
  final f = q['created_at'];
  if (f != null) {
    if (f.startsWith('lte.')) {
      final limit = DateTime.parse(f.substring(4));
      rows.removeWhere(
        (m) => DateTime.parse(m['created_at'] as String).isAfter(limit),
      );
    } else if (f.startsWith('gt.')) {
      final limit = DateTime.parse(f.substring(3));
      rows.removeWhere(
        (m) => !DateTime.parse(m['created_at'] as String).isAfter(limit),
      );
    }
  }
  rows.sort(
    (a, b) =>
        DateTime.parse(a['created_at'] as String)
            .compareTo(DateTime.parse(b['created_at'] as String)),
  );
  if ((q['order'] ?? '').startsWith('created_at.desc')) {
    rows = rows.reversed.toList();
  }
  if (q['limit'] != null) {
    final l = int.parse(q['limit']!);
    rows = rows.take(l).toList();
  }
  return http.Response(
    jsonEncode(rows),
    200,
    request: req,
    headers: {'content-type': 'application/json'},
  );
}

String session() {
  String b64(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return jsonEncode({
    'access_token': [
      b64({'alg': 'none'}),
      b64({'sub': 'me', 'exp': 4102444800, 'aud': 'authenticated'}),
      'x',
    ].join('.'),
    'token_type': 'bearer',
    'expires_in': 3600,
    'expires_at': 4102444800,
    'refresh_token': 'r',
    'user': {
      'id': 'me',
      'aud': 'authenticated',
      'app_metadata': <String, Object?>{},
      'user_metadata': <String, Object?>{},
      'created_at': '2026-01-01T00:00:00Z',
    },
  });
}

ProviderContainer app() {
  late final ProviderContainer c;
  c = ProviderContainer.test(
    overrides: [
      chatRepositoryProvider.overrideWithValue(chat),
      presenceRepositoryProvider.overrideWithValue(PresenceFake()),
      ...videoOverrides(),
      sessionControllerProvider.overrideWith(() => _Session()),
      messageStoreProvider.overrideWith((ref) => store),
      messageOpenerProvider.overrideWith((ref) => opener),
    ],
  );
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

void main() {
  setUp(() async {
    final h = await StoreHarness.create();
    store = h.open(owner: 'me', key: await h.newKey());
    addTearDown(store.close);
    opener = StoreMessageOpener(
      me: () => 'me',
      engine: () => ScriptEngine(),
      store: () => store,
      peerKey: FakePeerKeys().call,
      memory: () => FakeSecurityCodeStore(),
    );
    client = SupabaseClient(
      'http://supabase.test',
      'publishable-key',
      httpClient: MockClient(serve),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await client.auth.recoverSession(session());
    chat = _Repo()..real = SupabaseChatRepository(client, opener: opener);
  });

  for (final (name, set) in [
    ('honest server', <int>{}),
    (
      'server labels some rows with another chat',
      {for (var i = 5; i < 150; i += 10) i},
    ),
    (
      'a stretch of 120 rows of another chat, longer than a page',
      {for (var i = 15; i <= 134; i++) i},
    ),
  ]) {
    test(name, timeout: const Timeout(Duration(minutes: 2)), () async {
      lying = set;
      final c = app();
      await openChat(c);
      for (var k = 0; k < 12; k++) {
        await c.read(messagesProvider.notifier).loadOlder();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final ids = (c.read(messagesProvider).value ?? const <Message>[])
          .map((m) => m.id)
          .toList();
      expect(ids.toSet(), {
        for (var i = 0; i < 150; i++)
          if (!lying.contains(i)) 'h$i',
      });
      expect(ids.length, ids.toSet().length);
      final n = chat.reads;
      await c.read(messagesProvider.notifier).loadOlder();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(chat.reads, n);
      for (final conv in ['c1', 'c2']) {
        expect(
          (await store.newest(
            conv,
            limit: 500,
          )).map((m) => int.parse(m.id.substring(1))).where(lying.contains),
          isEmpty,
        );
      }
    });
  }
}

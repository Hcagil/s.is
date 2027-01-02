@Tags(['integration'])
library;

// ignore_for_file: no_leading_underscores_for_local_identifiers

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/dead_host.dart';
import '../support/reach.dart';
import '../support/service_key.dart';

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

T _ok<T>(Result<T> r) {
  if (r case Err(:final failure)) fail(failure.message);
  return (r as Ok<T>).value;
}

class _Busy extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(
        Stream.value(utf8.encode('busy')),
        503,
        request: request,
      );
}

Future<String> _newUser() async {
  final response = await HttpClient()
      .postUrl(Uri.parse('$_url/auth/v1/admin/users'))
      .then((req) {
        req.headers.set('apikey', serviceKey());
        req.headers.set('Authorization', 'Bearer ${serviceKey()}');
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            'email': 'dp-${DateTime.now().microsecondsSinceEpoch}@mail.test',
            'password': _password,
            'email_confirm': true,
          }),
        );
        return req.close();
      });
  expect(response.statusCode, 200);
  final body = await response.transform(utf8.decoder).join();
  return (jsonDecode(body) as Map<String, dynamic>)['id'] as String;
}

Future<void> _deleteUser(String id) async {
  final response = await HttpClient()
      .deleteUrl(Uri.parse('$_url/auth/v1/admin/users/$id'))
      .then((req) {
        req.headers.set('apikey', serviceKey());
        req.headers.set('Authorization', 'Bearer ${serviceKey()}');
        return req.close();
      });
  expect(response.statusCode, 200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late SupabaseClient ash, service;

  setUpAll(() async {
    ash = await _signedIn('dc-ash@mail.test');
    service = SupabaseClient(_url, serviceKey());
  });

  Future<String> _chat(List<String> members, {String? title}) async {
    final row = await service
        .from('conversations')
        .insert({
          'direct_key': 'dp-${DateTime.now().microsecondsSinceEpoch}',
          'title': title,
        })
        .select('id')
        .single();
    final id = row['id'] as String;
    for (final m in members) {
      await service.from('conversation_members').insert({
        'conversation_id': id,
        'user_id': m,
        if (title != null && m == members.first) 'role': 'admin',
      });
    }
    return id;
  }

  Future<void> expectPeer(SupabaseClient c, String id, String other) async =>
      expect(_ok(await SupabaseChatRepository(c).directPeer(id)), other);

  Future<void> expectDenied(SupabaseClient c, String id) async {
    final r = await SupabaseChatRepository(c).directPeer(id);
    expect(r, isA<Err<String>>());
    expect((r as Err<String>).failure, isA<DeniedFailure>());
  }

  Future<void> expectNetwork(SupabaseClient c, String id) async {
    final r = await SupabaseChatRepository(c).directPeer(id);
    expect(r, isA<Err<String>>());
    expect((r as Err<String>).failure, isA<NetworkFailure>());
  }

  test('a real 1:1, also after the caller deleted it', () async {
    final bea = await _signedIn('dc-bea@mail.test');
    await findByTag(ash, [bea]);
    final id = _ok(
      await SupabaseChatRepository(ash)
          .startDirectConversation(bea.auth.currentUser!.id),
    );
    await expectPeer(ash, id, bea.auth.currentUser!.id);
    await ash.rpc('hide_chat', params: {'conversation': id});
    await expectPeer(ash, id, bea.auth.currentUser!.id);
  });

  test('stranger', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x]);
    await expectPeer(ash, c, x);
    final cyd = await _signedIn('dc-cyd@mail.test');
    await expectDenied(cyd, c);
  });

  test('titled', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x]);
    await expectPeer(ash, c, x);
    await service.from('conversations').update({'title': 'dp'}).eq('id', c);
    await expectDenied(ash, c);
  });

  test('group of two', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x], title: 'g');
    await expectDenied(ash, c);
    final one = await _chat([me, x]);
    await expectPeer(ash, one, x);
  });

  test('two other members', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x]);
    await expectPeer(ash, c, x);
    final y = await _newUser();
    await service.from('conversation_members').insert({
      'conversation_id': c,
      'user_id': y,
    });
    await expectDenied(ash, c);
  });

  test('other left', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x]);
    await expectPeer(ash, c, x);
    await service
        .from('conversation_members')
        .update({
          'left_at': DateTime.now().toUtc().toIso8601String(),
          'left_reason': 'left',
        })
        .eq('conversation_id', c)
        .eq('user_id', x);
    await expectDenied(ash, c);
  });

  test('other account deleted', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x]);
    await expectPeer(ash, c, x);
    await _deleteUser(x);
    await expectDenied(ash, c);
  });

  test('signed out', () async {
    final cyd = await _signedIn('dc-cyd@mail.test');
    final x = await _newUser();
    final c = await _chat([cyd.auth.currentUser!.id, x]);
    await expectPeer(cyd, c, x);
    await cyd.auth.signOut();
    await expectDenied(cyd, c);
  });

  test('offline and busy are retryable', () async {
    final me = ash.auth.currentUser!.id;
    final x = await _newUser();
    final c = await _chat([me, x]);
    await expectPeer(ash, c, x);
    await expectNetwork(await deadButSignedIn(ash), c);
    final busy = SupabaseClient(
      _url,
      _key,
      httpClient: _Busy(),
      authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
    );
    await busy.auth.recoverSession(
      jsonEncode(ash.auth.currentSession!.toJson()),
    );
    await expectNetwork(busy, c);
  }, timeout: const Timeout(Duration(minutes: 2)));
}

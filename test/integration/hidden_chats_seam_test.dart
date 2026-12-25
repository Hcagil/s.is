// Hidden chats seam test – verifies hiddenChats getter after hiding or leaving chats
// (SupabaseChatRepository, SupabaseGroupSettingsRepository)
// against the local stack.
@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/message.dart';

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

T _ok<T>(Result<T> r, [String what = '']) {
  if (r case Err(:final failure)) fail('$what refused: ${failure.message}');
  return (r as Ok<T>).value;
}

String _nonce() => DateTime.now().microsecondsSinceEpoch.toString();


String idOf(SupabaseClient c) => c.auth.currentUser!.id;

Future<String> direct(SupabaseClient a, SupabaseClient b) async {
  final id = _ok(
    await SupabaseChatRepository(a).startDirectConversation(idOf(b)),
    'start 1:1',
  );
  await service.from('chat_hides').delete().eq('conversation_id', id);
  for (final c in [a, b]) {
    _ok(
      await SupabaseChatRepository(
        c,
      ).send(id: randomMessageId(), conversationId: id, body: 'dc ${_nonce()}'),
      'send',
    );
  }
  return id;
}

Future<String> group(SupabaseClient admin, List<SupabaseClient> others) async {
  final id = _ok(
    await SupabaseChatRepository(admin).startGroupConversation(
      title: 'dc ${_nonce()}',
      memberIds: [for (final o in others) idOf(o)],
    ),
    'start group',
  );
  _ok(
    await SupabaseChatRepository(admin)
        .send(id: randomMessageId(), conversationId: id, body: 'dc group'),
    'send',
  );
  return id;
}

late SupabaseClient ash, bea, cyd, service;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUpAll(() async {
    ash = await _signedIn('dc-ash@mail.test');
    bea = await _signedIn('dc-bea@mail.test');
    cyd = await _signedIn('dc-cyd@mail.test');
    service = SupabaseClient(_url, serviceKey());
    for (final c in [ash, bea, cyd]) {
      await c
          .from('profiles')
          .update({'onboarding_done': true})
          .eq('user_id', idOf(c));
    }
    try {
      await findByTag(ash, [bea, cyd]);
      await findByTag(bea, [cyd]);
    } on PostgrestException catch (e) {
      if (e.code != 'RLMT1') rethrow;
    }
  });

  tearDownAll(() async {
    for (final c in [ash, bea, cyd, service]) {
      await c.dispose();
    }
  });

  test('a hidden 1:1 is in hiddenChats', () async {
    final id = await direct(ash, bea);
    await ash.rpc('hide_chat', params: {'conversation': id});
    final repo = SupabaseChatRepository(ash);
    _ok(await repo.conversations(), 'list');
    expect(repo.hiddenChats, contains(id));
    final ids = [for (final c in _ok(await repo.conversations(), 'list')) c.id];
    expect(ids, isNot(contains(id)));
  });

  test(
    'a group that was left and then deleted is not in hiddenChats',
    () async {
      final g = await group(ash, [bea, cyd]);
      await bea.rpc('leave_group', params: {'conversation': g});
      await bea.rpc('hide_chat', params: {'conversation': g});
      final repo = SupabaseChatRepository(bea);
      _ok(await repo.conversations(), 'list');
      expect(repo.hiddenChats, isNot(contains(g)));
    },
  );
}

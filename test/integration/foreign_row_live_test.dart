@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/data/supabase_chat_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/reach.dart';

/// A live insert event whose row is labelled with another chat must not come
/// out of that chat's live stream.

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);
const _password = 'int-pw';

SupabaseClient _client() => SupabaseClient(
  _url,
  _key,
  authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
);

Future<SupabaseClient> _signedIn(String email) async {
  final client = _client();
  try {
    await client.auth.signInWithPassword(email: email, password: _password);
  } on AuthException {
    await client.auth.signUp(email: email, password: _password);
  }
  expect(client.auth.currentUser, isNotNull, reason: 'sign-in failed');
  expect(
    await client.rpc('activate_session'),
    isTrue,
    reason: 'activate_session refused an allowlisted user',
  );
  return client;
}

/// A synthetic Realtime insert frame carrying one row.
Map<String, dynamic> _frame(
  String id,
  String conversationId,
  String sender,
  String body,
) => {
  'type': 'INSERT',
  'schema': 'public',
  'table': 'messages',
  'commit_timestamp': DateTime.now().toUtc().toIso8601String(),
  'columns': <Map<String, dynamic>>[
    {'name': 'id', 'type': 'uuid'},
    {'name': 'conversation_id', 'type': 'uuid'},
    {'name': 'sender_id', 'type': 'uuid'},
    {'name': 'body', 'type': 'text'},
    {'name': 'created_at', 'type': 'timestamptz'},
  ],
  'record': <String, dynamic>{
    'id': id,
    'conversation_id': conversationId,
    'sender_id': sender,
    'body': body,
    'created_at': DateTime.now().toUtc().toIso8601String(),
  },
  'old_record': <String, dynamic>{},
  'errors': null,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  SupabaseClient? annClient;
  SupabaseClient? bobClient;

  setUpAll(() async {
    bobClient = await _signedIn('it-bob@mail.test');
    annClient = await _signedIn('it-ann@mail.test');
  });

  tearDownAll(() async {
    await annClient?.dispose();
    await bobClient?.dispose();
  });

  test('a live row labelled with another chat does not come out of the chat stream', () async {
    final ann = SupabaseChatRepository(annClient!);
    final bob = SupabaseChatRepository(bobClient!);

    await findByTag(annClient!, [bobClient!]);
    final started = await ann.startDirectConversation(
      bobClient!.auth.currentUser!.id,
    );
    final conversationId = (started as Ok<String>).value;

    final opened = await bob.incoming(conversationId);
    expect(opened, isA<Ok<Stream<Message>>>(), reason: 'subscription refused');
    final stream = (opened as Ok<Stream<Message>>).value;

    final events = <Message>[];
    final sub = stream.listen(events.add);
    addTearDown(sub.cancel);

    // The repository's own channel for this conversation: `incoming`
    // resolved, so the join already completed and the binding is live.
    final channel = bobClient!.getChannels().singleWhere(
      // The SDK marks this internal, but it is the only public way to tell
      // the repository's channels apart by the conversation they serve.
      // ignore: invalid_use_of_internal_member
      (c) => c.topic == 'realtime:messages:$conversationId',
      orElse: () => fail(
        'the repository did not leave a channel for this conversation '
        'behind -- getChannels() cannot find what incoming() joined',
      ),
    );

    // Trigger a foreign insert first
    channel.trigger(
      'insert',
      _frame(
        '00000000-0000-4000-8000-0000000000f1',
        '00000000-0000-4000-8000-0000000000c2',
        annClient!.auth.currentUser!.id,
        'foreign',
      ),
    );

    // Then trigger a legitimate insert in the correct conversation
    channel.trigger(
      'insert',
      _frame(
        '00000000-0000-4000-8000-0000000000a1',
        conversationId,
        annClient!.auth.currentUser!.id,
        'honest',
      ),
    );

    // Wait for the honest message to arrive
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (events.isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(
      events.map((m) => m.body).toList(),
      equals(['honest']),
      reason: 'only the honest message should appear in the stream',
    );
  }, timeout: const Timeout(Duration(seconds: 30)));
}

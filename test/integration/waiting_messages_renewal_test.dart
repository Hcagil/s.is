@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/busy_host.dart';

const url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);

Future<SupabaseClient> liveUser() async {
  final client = SupabaseClient(
    url,
    key,
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  const email = 'fl-sana@mail.test';
  const password = 'int-pw';
  try {
    await client.auth.signInWithPassword(email: email, password: password);
  } on AuthException {
    await client.auth.signUp(email: email, password: password);
  }
  expect(await client.rpc('activate_session'), isTrue);
  expect(client.auth.currentSession, isNotNull);
  return client;
}

void main() {
  HttpOverrides.global = null;
  const timeout = Timeout(Duration(minutes: 3));

  late SupabaseClient live;
  late SupabaseClient door;
  late BusyHost host;

  setUp(() async {
    live = await liveUser();
    host = BusyHost();
    door = await busySignedIn(live, host);
    host.authRequests.clear();
  });

  tearDown(() async {
    await door.dispose();
    await live.dispose();
  });

  int renewals() =>
      host.authRequests.where((r) => r.grant == 'refresh_token').length;

  test('a 429 on the renewal: one request while the server asks to wait, the person stays signed in, then it works', () async {
    var busy = true;
    host.auth = (grant) => busy && grant == 'refresh_token'
        ? const BusyAnswer(429, headers: {'retry-after': '8'})
        : null;

    final events = <AuthChangeEvent>[];
    final sub = door.auth.onAuthStateChange.listen(
      (s) => events.add(s.event),
      onError: (_) {},
    );

    final done = door.auth.refreshSession().then<Object?>(
      (_) => null,
      onError: (Object e) => e,
    );

    await Future<void>.delayed(const Duration(seconds: 7));

    expect(renewals(), 1, reason: 'asked again before the server allowed it');
    expect(
      door.auth.currentSession,
      isNotNull,
      reason: 'signed out by a busy server',
    );
    expect(events, isNot(contains(AuthChangeEvent.signedOut)));

    busy = false;
    await done;
    await Future<void>.delayed(const Duration(seconds: 2));

    final r = await door.auth.refreshSession();
    expect(r.session, isNotNull);
    await sub.cancel();
  }, timeout: timeout);

  test(
    'a 429 with no Retry-After on the renewal still waits, then works',
    () async {
      var busy = true;
      host.auth = (grant) =>
          busy && grant == 'refresh_token' ? const BusyAnswer(429) : null;

      final done = door.auth.refreshSession().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );

      await Future<void>.delayed(const Duration(milliseconds: 1500));

      expect(renewals(), 1, reason: 'no default wait');
      expect(door.auth.currentSession, isNotNull);

      busy = false;
      await done;

      Session? session;
      try {
        session = (await door.auth.refreshSession()).session;
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 61));
        session = (await door.auth.refreshSession()).session;
      }
      expect(session, isNotNull);
    },
    timeout: timeout,
  );

  test('a 429 from the database never holds back a renewal', () async {
    host.script = (n, {required files}) =>
        const BusyAnswer(429, headers: {'retry-after': '60'});

    await expectLater(
      door.from('messages').insert({'id': 'x'}),
      throwsA(anything),
    );

    final r = await door.auth.refreshSession();
    expect(r.session, isNotNull);
    expect(renewals(), 1);
  }, timeout: timeout);

  test('a 429 on a password sign-in is passed on as before, and the next attempt is sent', () async {
    host.auth = (grant) => grant == 'password'
        ? const BusyAnswer(
            429,
            body: '{"code":429,"msg":"too many requests"}',
            headers: {'retry-after': '60'},
          )
        : null;

    for (var i = 0; i < 2; i++) {
      await expectLater(
        door.auth.signInWithPassword(
          email: 'fl-nobody@mail.test',
          password: 'int-pw',
        ),
        throwsA(
          isA<AuthApiException>().having(
            (e) => e.statusCode,
            'statusCode',
            '429',
          ),
        ),
      );
    }

    expect(host.authRequests.where((r) => r.grant == 'password'), hasLength(2));
    expect(door.auth.currentSession, isNotNull);
  }, timeout: timeout);
}

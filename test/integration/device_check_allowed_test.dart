// needs fixture rows from test/integration/fixtures/staff_registry.sql
@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/device_check/data/phone_device_tries.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);
const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);

SupabaseClient _client() => SupabaseClient(
  _url,
  _key,
  authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
);

Future<SupabaseClient> _signedIn(String email) async {
  final c = _client();
  await c.auth.signInWithPassword(email: email, password: 'int-pw');
  expect(await c.rpc('activate_session'), isTrue);
  return c;
}

void main() {
  test('listed account: yes', () async {
    final c = await _signedIn('dc-listed@sis.test');
    final allowed = await PhoneDeviceTries(
      c,
      ensureGoogle: () async {},
    ).allowed();
    expect(allowed, isTrue);
  });

  test('other member: no', () async {
    final c = await _signedIn('dc-other@sis.test');
    final allowed = await PhoneDeviceTries(
      c,
      ensureGoogle: () async {},
    ).allowed();
    expect(allowed, isFalse);
  });

  test('signed out: no', () async {
    var answer = false;
    try {
      answer = await PhoneDeviceTries(
        _client(),
        ensureGoogle: () async {},
      ).allowed();
    } on Object catch (_) {}
    expect(answer, isFalse);
  });
}

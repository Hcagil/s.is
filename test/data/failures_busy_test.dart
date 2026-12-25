import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../support/waiting_server.dart';

/// Which server answers are worth another try. A busy server (408, 429, 5xx) or an expired sign-in can work a moment later, so the failure must be retryable; a refusal can never change by itself and must not be. The expired and refused bodies below were read from the real local stack on 2026-12-24.
const again = [
  ('database 408', 408, 'busy', false),
  ('database 429', 429, 'busy', false),
  ('database 500', 500, 'busy', false),
  ('database 502', 502, 'busy', false),
  ('database 503', 503, 'busy', false),
  ('database 504', 504, 'busy', false),
  (
    'database 503 with a JSON code',
    503,
    '{"code":"PGRST002","details":null,"hint":null,"message":"Could not query the database for the schema cache. Retrying."}',
    false,
  ),
  ('storage 429', 429, 'busy', true),
  ('storage 500', 500, 'busy', true),
  ('storage 502', 502, 'busy', true),
  ('storage 503', 503, 'busy', true),
  ('storage 504', 504, 'busy', true),
  (
    'database: sign-in expired',
    401,
    '{"code":"PGRST303","details":null,"hint":null,"message":"JWT expired"}',
    false,
  ),
  (
    'storage: sign-in expired',
    400,
    r'{"statusCode":"403","error":"Unauthorized","message":"\"exp\" claim timestamp check failed","code":"AccessDenied"}',
    true,
  ),
];

const never = [
  (
    'database: not allowed (42501)',
    403,
    '{"code":"42501","details":null,"hint":null,"message":"new row violates row-level security policy"}',
    false,
  ),
  (
    'database: I blocked this person (BLCK1)',
    400,
    '{"code":"BLCK1","details":null,"hint":null,"message":"blocked"}',
    false,
  ),
  (
    'database: a broken rule (23514)',
    400,
    '{"code":"23514","details":null,"hint":null,"message":"violates check constraint"}',
    false,
  ),
  (
    'storage: not allowed',
    400,
    '{"statusCode":"403","error":"Unauthorized","message":"new row violates row-level security policy","code":"AccessDenied"}',
    true,
  ),
  (
    'storage: too large (413)',
    413,
    '{"statusCode":"413","error":"Payload too large","message":"The object exceeded the maximum allowed size"}',
    true,
  ),
];

void main() {
  group('try again', () {
    for (final (name, status, body, storage) in again) {
      test(name, () async {
        final f = await failureFor(status, body: body, storage: storage);
        expect(f, isA<NetworkFailure>());
        expect(
          (f as NetworkFailure).retryable,
          isTrue,
          reason: '$name counts as final: the waiting message is given up',
        );
      });
    }
  });

  group('final', () {
    for (final (name, status, body, storage) in never) {
      test(name, () async {
        final f = await failureFor(status, body: body, storage: storage);
        expect(
          f is NetworkFailure && f.retryable,
          isFalse,
          reason: '$name can never work: trying again is useless',
        );
      });
    }
  });
}

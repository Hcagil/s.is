import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/data/failures.dart';
import 'package:sis/data/sis_http_client.dart';

/// Helper that returns a MockClient which always replies with the given
/// status code and a Retry‑After header containing [retryAfter].
MockClient wire(int status, String retryAfter) => MockClient(
  (r) async => http.Response(
    'busy',
    status,
    request: r,
    headers: {'retry-after': retryAfter, 'content-type': 'text/plain'},
  ),
);

void main() {
  const hugeValues = [
    '9000000000000',
    '99999999999999999999',
    '9223372036854775807',
  ];
  const statuses = [503, 429];

  for (final status in statuses) {
    for (final value in hugeValues) {
      test(
        '$status with Retry-After $value is an answer, not a crash',
        () async {
          final client = SisHttpClient(wire(status, value));
          final r = await client.send(
            http.Request('POST', Uri.parse('http://x.test/rest/v1/messages')),
          );
          expect(r.statusCode, status);
        },
      );
    }
  }

  // The following tests use the real Supabase SDK to verify that the
  // client still reports a retryable NetworkFailure when the Retry‑After
  // header is huge.

  test(
    'a database insert answered with a huge Retry-After stays retryable',
    () async {
      final httpClient = SisHttpClient(wire(503, '9000000000000'));
      final c = SupabaseClient(
        'http://busy.test',
        'k',
        httpClient: httpClient,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      try {
        await c.from('messages').insert({'id': 'x'});
        fail('no error');
      } on TestFailure catch (_) {
        rethrow;
      } catch (e) {
        final f = readableFailure(e);
        expect(f, isA<NetworkFailure>());
        expect((f as NetworkFailure).retryable, isTrue);
      } finally {
        await c.dispose();
      }
    },
  );

  test(
    'a file upload answered with a huge Retry-After stays retryable',
    () async {
      final httpClient = SisHttpClient(wire(503, '9000000000000'));
      final c = SupabaseClient(
        'http://busy.test',
        'k',
        httpClient: httpClient,
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      try {
        await c.storage
            .from('attachments')
            .uploadBinary('c1/x', Uint8List.fromList([1]));
        fail('no error');
      } on TestFailure catch (_) {
        rethrow;
      } catch (e) {
        final f = readableFailure(e);
        expect(f, isA<NetworkFailure>());
        expect((f as NetworkFailure).retryable, isTrue);
      } finally {
        await c.dispose();
      }
    },
  );
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/data/supabase_admin_panels_repository.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../support/l10n.dart';

/// Helper that creates a [SupabaseClient] backed by a [MockClient].
SupabaseClient clientWith(int status, String body) {
  final mock = MockClient((request) async {
    return http.Response(
      body,
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  });
  return SupabaseClient(
    'https://example.supabase.co',
    'public-anon-key',
    httpClient: mock,
  );
}

Failure? failureOf(Result r) {
  return switch (r) {
    Err(:final failure) => failure,
    _ => null,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AdminKeyStore store;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    store = AdminKeyStore();
  });

  group('SupabaseAdminPanelsRepository rate limit and denied failures', () {
    test(
      'status() returns NetworkFailure with adminRate message on RLMT1',
      () async {
        final client = clientWith(
          400,
          jsonEncode({
            "code": "RLMT1",
            "message": "rate limit",
            "details": null,
            "hint": null,
          }),
        );
        final repo = SupabaseAdminPanelsRepository(client, store);
        final result = await repo.status();

        final failure = failureOf(result);
        expect(failure, isA<NetworkFailure>());
        expect(failure?.message, l10nEn.adminRate);
      },
    );

    test('status() returns DeniedFailure on 42501', () async {
      final client = clientWith(
        403,
        jsonEncode({
          "code": "42501",
          "message": "denied",
          "details": null,
          "hint": null,
        }),
      );
      final repo = SupabaseAdminPanelsRepository(client, store);
      final result = await repo.status();

      final failure = failureOf(result);
      expect(failure, isA<DeniedFailure>());
    });

    test(
      'fetch(0) returns NetworkFailure with adminRate message on RLMT1',
      () async {
        final client = clientWith(
          400,
          jsonEncode({
            "code": "RLMT1",
            "message": "rate limit",
            "details": null,
            "hint": null,
          }),
        );
        final repo = SupabaseAdminPanelsRepository(client, store);
        final result = await repo.fetch(0);

        final failure = failureOf(result);
        expect(failure, isA<NetworkFailure>());
        expect(failure?.message, l10nEn.adminRate);
      },
    );

    test('fetch(0) returns DeniedFailure on 42501', () async {
      final client = clientWith(
        403,
        jsonEncode({
          "code": "42501",
          "message": "denied",
          "details": null,
          "hint": null,
        }),
      );
      final repo = SupabaseAdminPanelsRepository(client, store);
      final result = await repo.fetch(0);

      final failure = failureOf(result);
      expect(failure, isA<DeniedFailure>());
    });
  });
}

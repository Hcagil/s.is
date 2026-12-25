import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/data/supabase_sticker_repository.dart';
import 'package:sis/features/chat/data/supabase_location_share_repository.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/data/sis_http_client.dart';

String part(Object o) =>
    base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');

class Fake extends http.BaseClient {
  int renewals = 0;
  bool hanging = false;
  final release = Completer<void>();
  final sentBy = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    final grant = r.url.queryParameters['grant_type'];
    if (grant == 'password') {
      final body = jsonDecode(
        await r.finalize().bytesToString(),
      ) as Map<String, dynamic>;
      final email = body['email'] as String;
      final who = email.startsWith('a') ? 'a' : 'b';
      final life = who == 'a' && renewals == 0 ? 20 : 3600;
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + life;
      final response = {
        'access_token':
            '${part({'alg': 'HS256'})}.${part({'sub': who, 'exp': exp})}.sig',
        'token_type': 'bearer',
        'expires_in': life,
        'refresh_token': 'r-$who',
        'user': {
          'id': who,
          'aud': 'authenticated',
          'app_metadata': {},
          'user_metadata': {},
          'created_at': '2026-01-01T00:00:00Z',
        },
      };
      return _streamed(r, 200, response);
    }
    if (grant == 'refresh_token') {
      renewals++;
      if (renewals > 6 && !release.isCompleted) {
        hanging = true;
        await release.future;
      }
      return _streamed(r, 500, {'message': 'x'});
    }
    if (r.url.path.endsWith('/auth/v1/logout')) {
      return _streamed(r, 204, {});
    }
    if (r.url.path.startsWith('/rest/v1/rpc/')) {
      final token = r.headers['Authorization']!.split(' ').last;
      final sub = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))),
      )['sub'];
      sentBy.add(sub);
      return _streamed(r, 204, {});
    }
    return _streamed(r, 204, {});
  }

  http.StreamedResponse _streamed(
    http.BaseRequest r,
    int status,
    Map<String, dynamic> body,
  ) {
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      request: r,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  final kinds = {
    'sticker': (SupabaseClient c) =>
        SupabaseStickerRepository(c).send('c1', 'm1', 's1'),
    'location': (SupabaseClient c) => SupabaseLocationShareRepository(c).send(
      'c1',
      'm1',
      SharedLocation(lat: 1, lng: 2, name: 'Pier', address: ''),
    ),
  };

  for (final kind in kinds.entries) {
    test(
      'a ${kind.key} of A never leaves with B\'s sign-in, waits, and goes as A later',
      () async {
        final fake = Fake();
        final c = SupabaseClient(
          'http://x.test',
          'k',
          httpClient: SisHttpClient(fake),
          authOptions: const AuthClientOptions(
            authFlowType: AuthFlowType.implicit,
            autoRefreshToken: false,
          ),
        );
        await c.auth.signInWithPassword(email: 'a@mail.test', password: 'p');
        Result<void>? result;
        final sending = kind.value(c).then((r) => result = r);
        // wait until either result is set or the fake is hanging
        for (var i = 0; i < 400 && result == null && !fake.hanging; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(
          result != null || fake.hanging,
          isTrue,
          reason:
              'setup: the send neither ended nor reached the second renewal',
        );
        await c.auth.signOut();
        await c.auth.signInWithPassword(email: 'b@mail.test', password: 'p');
        fake.release.complete();
        await sending;
        expect(
          fake.sentBy,
          isNot(contains('b')),
          reason: "A's ${kind.key} left with B's sign-in",
        );
        expect(result, isA<Err<void>>());
        final f = (result! as Err<void>).failure;
        expect(f, isA<NetworkFailure>());
        expect(
          (f as NetworkFailure).retryable,
          isTrue,
          reason: 'the message must wait',
        );
        // A comes back
        await c.auth.signOut();
        await c.auth.signInWithPassword(email: 'a@mail.test', password: 'p');
        fake.sentBy.clear();
        expect(await kind.value(c), isA<Ok<void>>());
        expect(fake.sentBy, ['a']);
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );

    test(
      'a ${kind.key}: the renewal ends before B is in, nothing goes out as B',
      () async {
        final fake = Fake();
        final c = SupabaseClient(
          'http://x.test',
          'k',
          httpClient: SisHttpClient(fake),
          authOptions: const AuthClientOptions(
            authFlowType: AuthFlowType.implicit,
            autoRefreshToken: false,
          ),
        );
        await c.auth.signInWithPassword(email: 'a@mail.test', password: 'p');
        Result<void>? result;
        final sending = kind.value(c).then((r) => result = r);
        // wait until either result is set or the fake is hanging
        for (var i = 0; i < 400 && result == null && !fake.hanging; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(
          result != null || fake.hanging,
          isTrue,
          reason:
              'setup: the send neither ended nor reached the second renewal',
        );
        await c.auth.signOut();
        fake.release.complete();
        await sending;
        await c.auth.signInWithPassword(email: 'b@mail.test', password: 'p');
        expect(fake.sentBy, isNot(contains('b')));
        expect(result, isA<Err<void>>());
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  }
}

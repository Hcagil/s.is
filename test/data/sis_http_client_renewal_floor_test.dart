import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sis/data/sis_http_client.dart';

class Fake extends http.BaseClient {
  Fake(this.status, this.retryAfter);
  final int status;
  final String retryAfter;
  int renewals = 0;
  final others = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    if (r.url.queryParameters['grant_type'] == 'refresh_token') {
      renewals++;
      return http.StreamedResponse(
        const Stream.empty(),
        renewals == 1 ? status : 200,
        request: r,
        headers: renewals == 1 ? {'retry-after': retryAfter} : {},
      );
    } else {
      others.add(r.url.toString());
      return http.StreamedResponse(const Stream.empty(), 200, request: r);
    }
  }
}

void renew(SisHttpClient c) {
  unawaited(
    c
        .send(
          http.Request(
            'POST',
            Uri.parse('http://x.test/auth/v1/token?grant_type=refresh_token'),
          ),
        )
        .then((r) => r.stream.drain<void>())
        .then((_) {}, onError: (_) {}),
  );
}

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  for (final pair in [
    [429, '0'],
    [429, '1'],
    [503, '0'],
    [503, '1'],
    [503, '30'],
  ]) {
    final status = pair[0] as int;
    final retryAfter = pair[1] as String;
    test(
      'a renewal refused with $status, Retry-After $retryAfter, is not asked again within 10 seconds',
      () async {
        final fake = Fake(status, retryAfter);
        final client = SisHttpClient(fake);
        renew(client);
        await wait(300);
        expect(fake.renewals, 1);
        for (var i = 0; i < 17; i++) {
          await wait(500);
          renew(client);
        } // about 8.8 s after the refusal
        await wait(100);
        expect(
          fake.renewals,
          1,
          reason: 'renewal reached the server again within 10 s',
        );
        if (retryAfter == '0' || retryAfter == '1') {
          await wait(3000);
          renew(client);
          await wait(300);
          expect(
            fake.renewals,
            greaterThanOrEqualTo(2),
            reason: 'held back for ever',
          );
        }
      },
      timeout: Timeout(const Duration(seconds: 60)),
    );
  }

  test('sign-in and database requests are not held back', () async {
    for (final status in [429, 503]) {
      final fake = Fake(status, '1');
      final client = SisHttpClient(fake);
      renew(client);
      await wait(300);
      await client
          .send(
            http.Request(
              'POST',
              Uri.parse('http://x.test/auth/v1/token?grant_type=password'),
            ),
          )
          .timeout(const Duration(seconds: 1));
      await client
          .send(
            http.Request('POST', Uri.parse('http://x.test/rest/v1/messages')),
          )
          .timeout(const Duration(seconds: 1));
      expect(fake.others, hasLength(2));
    }
  });
}

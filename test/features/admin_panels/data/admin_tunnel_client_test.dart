import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/features/admin_panels/data/admin_endpoint.dart';
import 'package:sis/features/admin_panels/data/admin_key_store.dart';

void main() {
  late HttpServer server;
  late String base;
  final seen = <Map<String, String>>[];

  setUpAll(() async {
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await utf8.decoder.bind(req).join();
      seen.add({
        'method': req.method,
        'path': req.uri.path,
        'apikey': req.headers.value('apikey') ?? '',
        'auth': req.headers.value('authorization') ?? '',
        'accept': req.headers.value('accept-profile') ?? '',
        'content': req.headers.value('content-profile') ?? '',
      });
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write('[{"epoch":7}]');
      await req.response.close();
    });
    base = 'http://127.0.0.1:${server.port}';
  });

  tearDownAll(() async {
    await server.close(force: true);
  });
  setUp(seen.clear);

  AdminEndpoint ep(String url, String token) =>
      AdminEndpoint(url: url, token: token, exp: 0, issued: 0, epoch: 7);

  test(
    'rpc goes to the endpoint url with token as key and bearer, schema panels',
    () async {
      final c = buildTunnelClient(ep(base, 'tok-test-1'));
      await c.rpc('admin_view_state');
      expect(seen.length, 1);
      final req = seen.first;
      expect(req['method'], 'POST');
      expect(req['path'], '/rest/v1/rpc/admin_view_state');
      expect(req['apikey'], 'tok-test-1');
      expect(req['auth'], 'Bearer tok-test-1');
      expect(req['content'], 'panels');
      await c.dispose();
    },
  );

  test('select sends accept profile panels', () async {
    final c = buildTunnelClient(ep(base, 'tok-test-2'));
    await c.from('t').select();
    expect(seen.length, 1);
    final req = seen.first;
    expect(req['method'], 'GET');
    expect(req['path'], '/rest/v1/t');
    expect(req['accept'], 'panels');
    expect(req['apikey'], 'tok-test-2');
    expect(req['auth'], 'Bearer tok-test-2');
    await c.dispose();
  });

  test('each endpoint uses its own token', () async {
    final c1 = buildTunnelClient(ep(base, 'tok-test-a'));
    final c2 = buildTunnelClient(ep(base, 'tok-test-b'));
    await c1.rpc('admin_view_state');
    await c2.rpc('admin_view_state');
    expect(seen.length, 2);
    expect(seen[0]['auth'], 'Bearer tok-test-a');
    expect(seen[0]['apikey'], 'tok-test-a');
    expect(seen[1]['auth'], 'Bearer tok-test-b');
    expect(seen[1]['apikey'], 'tok-test-b');
    await c1.dispose();
    await c2.dispose();
  });

  test('auth is not usable on the tunnel client (accessToken mode)', () async {
    final c = buildTunnelClient(ep(base, 'tok-test-3'));
    expect(() => c.auth, throwsA(isA<AuthException>()));
    await c.dispose();
  });
}

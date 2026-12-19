import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_server.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import '../../../support/preview_fixture.dart';
import '../../../support/preview_http.dart';

void main() {
  late Directory root;
  late PreviewBundle bundle;
  late PreviewServer s;

  Future<String> t() => Future.value(s.token);
  Future<String> h() => Future.value('127.0.0.1:${s.port}');

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pv_');
    bundle = await makePreviewBundle(root);
    s = await PreviewServer.start(bundle, onError: () {});
  });

  tearDown(() async {
    await s.stop();
    await s.stop(); // idempotent
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('non-GET methods get 405 with Allow GET', () async {
    final methods = ['POST', 'PUT', 'DELETE', 'PATCH', 'OPTIONS', 'HEAD'];
    for (final m in methods) {
      final resp = await rawRequest(
        s.port,
        method: m,
        path: '/${await t()}/index.html',
        host: await h(),
      );
      expect(resp.status, 405);
      expect(resp.headers['allow'], 'GET');
      expect(resp.headers.containsKey('content-security-policy'), true);
      if (m == 'HEAD') {
        expect(resp.body.isEmpty, true);
      }
    }
  });

  test('GET is the only method that serves', () async {
    final resp = await rawRequest(
      s.port,
      method: 'GET',
      path: '/${await t()}/index.html',
      host: await h(),
    );
    expect(resp.status, 200);
  });

  test('Host header', () async {
    final hosts = [
      'localhost:${s.port}',
      'evil.test',
      '127.0.0.1',
      '127.0.0.1:${s.port + 1}',
      '[::1]:${s.port}',
      '127.0.0.1:${s.port}.evil.test',
      null,
    ];
    for (final host in hosts) {
      final resp = await rawRequest(
        s.port,
        path: '/${await t()}/index.html',
        host: host,
      );
      expect(resp.status, 404);
      expect(resp.body.isEmpty, true);
    }
    final ok = await rawRequest(
      s.port,
      path: '/${await t()}/index.html',
      host: await h(),
    );
    expect(ok.status, 200);
  });

  test('base placeholder replaced once only in index.html', () async {
    final indexResp = await rawRequest(
      s.port,
      path: '/${await t()}/index.html',
      host: await h(),
    );
    final indexText = indexResp.text;
    expect(indexText.contains('<base href="/${await t()}/">'), true);
    expect(indexText.contains('/__sis_preview__/'), false);

    final jsResp = await rawRequest(
      s.port,
      path: '/${await t()}/main.dart.js',
      host: await h(),
    );
    expect(jsResp.text, 'var p="/__sis_preview__/";');
  });

  test('index without placeholder is refused', () async {
    final root2 = await Directory.systemTemp.createTemp('pv2_');
    final b2 = await makePreviewBundle(root2, indexHtml: '<html>none</html>');
    await expectLater(
      PreviewServer.start(b2, onError: () {}),
      throwsA(
        isA<PreviewRefused>().having(
          (e) => e.reason,
          'reason',
          PreviewRefusal.missingBase,
        ),
      ),
    );
    if (await root2.exists()) await root2.delete(recursive: true);
  });

  test(
    'after stop connections are refused and a new server has a new token',
    () async {
      final oldPort = s.port;
      final oldToken = await t();
      await s.stop();
      await expectLater(
        Socket.connect(
          InternetAddress.loopbackIPv4,
          oldPort,
          timeout: const Duration(seconds: 2),
        ),
        throwsA(anything),
      );

      final root3 = await Directory.systemTemp.createTemp('pv3_');
      final b3 = await makePreviewBundle(root3);
      s = await PreviewServer.start(b3, onError: () {});
      expect(s.token, isNot(oldToken));
      if (await root3.exists()) await root3.delete(recursive: true);
    },
  );

  test('connection cap', () async {
    final sockets = <Socket>[];
    for (var i = 0; i < 20; i++) {
      sockets.add(await Socket.connect(InternetAddress.loopbackIPv4, s.port));
    }
    await Future.delayed(const Duration(milliseconds: 300));
    final resp = await rawRequest(
      s.port,
      path: '/${await t()}/index.html',
      host: await h(),
    );
    expect(resp.status, 503);

    for (final sock in sockets) {
      sock.destroy();
    }
    await Future.delayed(const Duration(milliseconds: 500));
    final resp2 = await rawRequest(
      s.port,
      path: '/${await t()}/index.html',
      host: await h(),
    );
    expect(resp2.status, 200);
  });

  test('request line over 1 KiB', () async {
    final longPath = '/${await t()}/${'a' * 1200}';
    final resp = await rawRequest(s.port, path: longPath, host: await h());
    expect(resp.status, inInclusiveRange(400, 499));

    final ok = await rawRequest(
      s.port,
      path: '/${await t()}/index.html',
      host: await h(),
    );
    expect(ok.status, 200);
  });

  test('a handler that throws answers 500 with all security headers', () async {
    // Delete a file that exists in the bundle
    await File(bundle.files['main.dart.js']!).delete();

    // Trigger the handler by requesting the deleted file
    final resp = await rawRequest(
      s.port,
      method: 'GET',
      path: '/${await t()}/main.dart.js',
      host: await h(),
    );
    expect(resp.status, 500);
    expect(resp.headers['content-security-policy'], previewCsp);
    expect(resp.headers['x-content-type-options'], 'nosniff');
    expect(resp.headers['cache-control'], 'no-store');
    expect(resp.headers['referrer-policy'], 'no-referrer');
    expect(resp.headers['cross-origin-resource-policy'], 'same-origin');
    expect(resp.headers['permissions-policy'], isNotNull);

    // Ensure the server is still alive for other files
    final ok = await rawRequest(
      s.port,
      method: 'GET',
      path: '/${await t()}/index.html',
      host: await h(),
    );
    expect(ok.status, 200);
  });

  test('a reader that throws answers 500 with all security headers', () async {
    final s2 = await PreviewServer.start(
      bundle,
      onError: () {},
      readFile: (p) async => p.endsWith('main.dart.js')
          ? throw const FileSystemException('boom')
          : File(p).readAsBytes(),
    );
    addTearDown(s2.stop);

    final r = await rawRequest(
      s2.port,
      path: '/${s2.token}/main.dart.js',
      host: '127.0.0.1:${s2.port}',
    );
    expect(r.status, 500);
    expect(r.headers['content-security-policy'], previewCsp);
    expect(r.headers['x-content-type-options'], 'nosniff');
    expect(r.headers['cache-control'], 'no-store');
    expect(r.headers['referrer-policy'], 'no-referrer');
    expect(r.headers['cross-origin-resource-policy'], 'same-origin');
    expect(r.headers['permissions-policy'], isNotNull);

    final ok = await rawRequest(
      s2.port,
      path: '/${s2.token}/index.html',
      host: '127.0.0.1:${s2.port}',
    );
    expect(ok.status, 200);
  });
}

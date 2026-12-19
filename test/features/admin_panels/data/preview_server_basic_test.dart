import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_server.dart';
import 'package:sis/features/admin_panels/domain/preview_bundle_rules.dart';

import '../../../support/preview_fixture.dart';
import '../../../support/preview_http.dart';

void main() {
  late Directory root;
  late PreviewServer s;
  late PreviewBundle bundle;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('pv_');
    bundle = await makePreviewBundle(root);
    s = await PreviewServer.start(bundle, onError: () {});
  });

  tearDown(() async {
    await s.stop();
    root.deleteSync(recursive: true);
  });

  Future<RawResp> get(String path, {String? host}) =>
      rawRequest(s.port, path: path, host: host ?? '127.0.0.1:${s.port}');

  String t() => s.token;

  test('binds loopback only and different servers differ', () async {
    expect(s.entryUri.host, equals('127.0.0.1'));
    expect(s.entryUri.scheme, equals('http'));
    expect(s.entryUri.port, equals(s.port));
    expect(t(), matches(r'^[0-9a-f]{64}$'));

    final root2 = Directory.systemTemp.createTempSync('pv2_');
    final bundle2 = await makePreviewBundle(root2);
    final s2 = await PreviewServer.start(bundle2, onError: () {});
    expect(s2.port, isNot(equals(s.port)));
    expect(s2.token, isNot(equals(s.token)));
    await s2.stop();
    root2.deleteSync(recursive: true);

    // IPv6 loopback should fail
    await expectLater(
      Socket.connect(InternetAddress.loopbackIPv6, s.port),
      throwsA(anything),
    );

    // Non-loopback IPv4 addresses should fail
    for (final iface in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      for (final addr in iface.addresses) {
        if (addr.isLoopback) continue;
        await expectLater(
          Socket.connect(addr, s.port, timeout: const Duration(seconds: 2)),
          throwsA(anything),
        );
      }
    }
  });

  test('index served 200 with exact headers', () async {
    final resp = await get('/${t()}/index.html');
    expect(resp.status, equals(200));
    expect(resp.headers['content-type'], equals('text/html; charset=utf-8'));
    expect(resp.headers['content-security-policy'], equals(previewCsp));
    expect(resp.headers['x-content-type-options'], equals('nosniff'));
    expect(resp.headers['cache-control'], equals('no-store'));
    expect(resp.headers['referrer-policy'], equals('no-referrer'));
    expect(resp.headers['cross-origin-resource-policy'], equals('same-origin'));
    expect(
      resp.headers['permissions-policy'],
      equals('camera=(), microphone=(), geolocation=(), payment=(), usb=()'),
    );
    expect(resp.text, contains('<base href="/${t()}/">'));
    expect(resp.text, isNot(contains(previewPlaceholder)));
  });

  test('previewCsp is exactly the design string', () {
    expect(
      previewCsp,
      equals(
        "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; worker-src 'none'; child-src 'none'; frame-src 'none'; object-src 'none'; media-src 'none'; manifest-src 'none'; base-uri 'self'; form-action 'none'; frame-ancestors 'none'",
      ),
    );
  });

  test('MIME table', () async {
    final mimeMap = {
      'assets/f.otf': 'font/otf',
      'a.json': 'application/json',
      'b.png': 'image/png',
      'c.webp': 'image/webp',
      'd.wasm': 'application/wasm',
      'e.bin': 'application/octet-stream',
      'g.frag': 'application/octet-stream',
      'h.ttf': 'font/ttf',
      'i.woff2': 'font/woff2',
      'main.dart.js': 'text/javascript',
    };
    for (final entry in mimeMap.entries) {
      final resp = await get('/${t()}/${entry.key}');
      expect(resp.status, equals(200));
      expect(resp.headers['content-type'], equals(entry.value));
      if (entry.key != 'main.dart.js') {
        expect(resp.text, contains('x:${entry.key}'));
      }
      expect(resp.headers['content-security-policy'], equals(previewCsp));
      expect(resp.headers['x-content-type-options'], equals('nosniff'));
      expect(resp.headers['cache-control'], equals('no-store'));
      expect(resp.headers['referrer-policy'], equals('no-referrer'));
      expect(
        resp.headers['cross-origin-resource-policy'],
        equals('same-origin'),
      );
      expect(
        resp.headers['permissions-policy'],
        equals('camera=(), microphone=(), geolocation=(), payment=(), usb=()'),
      );
    }
  });

  test('token 404s with empty body', () async {
    final paths = [
      '/index.html',
      '/',
      '/${'0' * 64}/index.html',
      '/${t().substring(0, 63)}/index.html',
      '/${t()}x/index.html',
      '/${t().toUpperCase()}/index.html',
      '/${t()}',
      '/x/${t()}/index.html',
      '/${t()}/',
    ];
    for (final path in paths) {
      final resp = await get(path);
      expect(resp.status, equals(404));
      expect(resp.body.isEmpty, isTrue);
      expect(resp.headers['content-security-policy'], equals(previewCsp));
      expect(resp.headers['x-content-type-options'], equals('nosniff'));
    }
  });

  test('only manifest files are served', () async {
    final sentinelPath = '${bundle.dir}/sentinel.js';
    await File(sentinelPath).writeAsString('SENTINEL');
    final outsidePath = '${root.path}/outside.js';
    await File(outsidePath).writeAsString('OUT');

    final paths = [
      '/${t()}/sentinel.js',
      '/${t()}/nope.js',
      '/${t()}/../outside.js',
      '/${t()}/%2e%2e/outside.js',
      '/${t()}/a%2Fb',
      '/${t()}/index.html%00',
      '/${t()}/${'a' * 1100}.js',
      '/${t()}/index.html?x=1',
    ];
    for (final path in paths) {
      final resp = await get(path);
      if (path.endsWith('index.html?x=1')) {
        expect(resp.status, equals(200));
        expect(resp.text, contains('<base href="/${t()}/">'));
      } else {
        expect(resp.status, equals(404));
        expect(resp.body.isEmpty, isTrue);
      }
    }
  });

  test('constantTimeEquals', () {
    expect(constantTimeEquals('abc', 'abc'), isTrue);
    expect(constantTimeEquals('abc', 'abd'), isFalse);
    expect(constantTimeEquals('abc', 'ab'), isFalse);
    expect(constantTimeEquals('', ''), isTrue);
    final token1 = newPreviewToken();
    final token2 = newPreviewToken();
    expect(token1, matches(r'^[0-9a-f]{64}$'));
    expect(token2, matches(r'^[0-9a-f]{64}$'));
    expect(token1, isNot(equals(token2)));
  });
}

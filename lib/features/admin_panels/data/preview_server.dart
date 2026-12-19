import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../domain/preview_bundle_rules.dart';

const String previewBasePlaceholder = '/__sis_preview__/';
const int previewMaxConnections = 16;

/// The Content-Security-Policy sent with every response.
const String previewCsp =
    "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; "
    "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "
    "font-src 'self' data:; connect-src 'self'; worker-src 'none'; "
    "child-src 'none'; frame-src 'none'; object-src 'none'; "
    "media-src 'none'; manifest-src 'none'; base-uri 'self'; "
    "form-action 'none'; frame-ancestors 'none'";

/// A per-open secret: 32 random bytes as 64 lower-case hex characters.
String newPreviewToken() {
  final random = Random.secure();
  return List.generate(
    32,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Compares in time that does not depend on where the strings differ.
bool constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return d == 0;
}

/// Serves ONE unpacked preview bundle on 127.0.0.1 only, under a secret path.
final class PreviewServer {
  PreviewServer._(
    this._server,
    this._bundle,
    this._token,
    this._index,
    this._readFile,
  );

  final HttpServer _server;
  final PreviewBundle _bundle;
  final String _token;
  final Uint8List _index;
  final Future<Uint8List> Function(String path) _readFile;

  /// Binds loopback only, on a free port. [onError] runs if the server fails.
  /// [readFile] reads one bundle file (a seam for tests; may throw).
  static Future<PreviewServer> start(
    PreviewBundle bundle, {
    required void Function() onError,
    Future<Uint8List> Function(String path)? readFile,
  }) async {
    final indexPath = bundle.files['index.html'];
    if (indexPath == null) {
      throw const PreviewRefused(PreviewRefusal.missingRequired);
    }
    final content = await File(indexPath).readAsString();
    if (!content.contains(previewBasePlaceholder)) {
      throw const PreviewRefused(PreviewRefusal.missingBase);
    }
    final token = newPreviewToken();
    final index = Uint8List.fromList(
      utf8.encode(content.replaceFirst(previewBasePlaceholder, '/$token/')),
    );
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: previewMaxConnections,
    );
    // Dart destroys an idle connection at the second timer tick (between 1x and
    // 2x this value), so 7 s keeps the worst case under the design's 15 s.
    server.idleTimeout = const Duration(seconds: 7);
    final instance = PreviewServer._(
      server,
      bundle,
      token,
      index,
      readFile ?? (path) => File(path).readAsBytes(),
    );
    server.listen(
      instance._handleGuarded,
      onError: (Object e) {
        dev.log('server error: ${e.runtimeType}', name: 'sis.preview');
        onError();
      },
      cancelOnError: false,
    );
    return instance;
  }

  int get port => _server.port;

  /// The only page the WebView may load first.
  Uri get entryUri => Uri.http('127.0.0.1:$port', '/$_token/index.html');

  String get token => _token;

  /// Stops listening and drops every open connection.
  Future<void> stop() => _server.close(force: true);

  Future<void> _handleGuarded(HttpRequest request) async {
    var failed = false;
    try {
      await _handle(request);
    } catch (e) {
      failed = true;
      dev.log('request error: ${e.runtimeType}', name: 'sis.preview');
    }
    if (!failed) return;
    try {
      await _reply(request.response, 500);
    } catch (_) {
      // Already committed or the client is gone: just end the response.
      unawaited(
        request.response.close().catchError((Object _) => request.response),
      );
    }
  }

  Future<void> _reply(
    HttpResponse r,
    int status, {
    String? mime,
    Uint8List? bytes,
  }) async {
    r.statusCode = status;
    r.headers.set('Content-Security-Policy', previewCsp);
    r.headers.set('X-Content-Type-Options', 'nosniff');
    r.headers.set('Cache-Control', 'no-store');
    r.headers.set('Referrer-Policy', 'no-referrer');
    r.headers.set('Cross-Origin-Resource-Policy', 'same-origin');
    r.headers.set(
      'Permissions-Policy',
      'camera=(), microphone=(), geolocation=(), payment=(), usb=()',
    );
    if (mime != null) r.headers.set('Content-Type', mime);
    if (bytes != null) {
      r.contentLength = bytes.length;
      r.add(bytes);
    }
    await r.close();
  }

  Future<void> _handle(HttpRequest request) async {
    final r = request.response;
    if (_server.connectionsInfo().total > previewMaxConnections) {
      return _reply(r, 503);
    }
    if (request.method != 'GET') {
      r.headers.set('Allow', 'GET');
      return _reply(r, 405);
    }
    if (request.headers.value('host') != '127.0.0.1:${_server.port}') {
      return _reply(r, 404);
    }
    final raw = request.uri.toString();
    if (raw.length > 1024 || raw.contains('%')) return _reply(r, 404);
    final parts = request.uri.path.split('/');
    if (parts.length < 3 ||
        parts[0] != '' ||
        !constantTimeEquals(parts[1], _token)) {
      return _reply(r, 404);
    }
    final name = parts.sublist(2).join('/');
    final mime = previewMimeFor(name);
    if (mime == null) return _reply(r, 404);
    if (name == 'index.html') {
      return _reply(r, 200, mime: mime, bytes: _index);
    }
    final path = _bundle.files[name];
    if (path == null) return _reply(r, 404);
    return _reply(r, 200, mime: mime, bytes: await _readFile(path));
  }
}

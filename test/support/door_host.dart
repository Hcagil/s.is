import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/data/sis_http_client.dart';

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);

const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);

/// The real local server behind a door that a test opens and shuts per kind of request,
/// and that writes down every write with the server's real answer.
class DoorHost extends http.BaseClient {
  final http.Client _inner = http.Client();

  /// If false: every request fails as without internet.
  bool online = true;

  /// If false: only requests that carry a message fail as without internet.
  bool sendsOnline = true;

  /// Requests, reads too, that failed as without internet.
  int refused = 0;

  /// While set, a hide_chat request waits for it before it leaves.
  Future<void>? holdHide;

  /// One line per write (method not GET and not HEAD), in the order the answers came.
  final log = <String>[];

  /// Only requests that carry a message and hide_chat get through
  bool onlyDeleteAndSends = false;

  /// Every request body the app tried to send, also refused ones
  final bodies = <String>[];

  bool _carriesMessage(http.BaseRequest r) {
    if (r.method == 'GET' || r.method == 'HEAD') return false;
    if (r.method == 'POST' && r.url.path == '/rest/v1/messages') return true;
    if (!['GET', 'HEAD'].contains(r.method) &&
        r.url.path.startsWith('/storage/v1/')) {
      return true;
    }
    return false;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final write = request.method != 'GET' && request.method != 'HEAD';
    final message = _carriesMessage(request);

    if (path.endsWith('/rpc/hide_chat')) await holdHide;

    // The app's client streams its requests: read the bytes, then send a copy.
    final sent = await request.finalize().toBytes();
    if (sent.isNotEmpty) bodies.add(utf8.decode(sent, allowMalformed: true));

    if (!online ||
        (message && !sendsOnline) ||
        (onlyDeleteAndSends && !message && !path.endsWith('/rpc/hide_chat'))) {
      refused++;
      if (write) {
        log.add(
          '${request.method} $path${message ? ' [message]' : ''} -> no internet',
        );
      }
      throw const SocketException('offline (test)');
    }

    final answer = await _inner.send(
      http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..followRedirects = request.followRedirects
        ..bodyBytes = sent,
    );
    if (!write) return answer;

    final bytes = await answer.stream.toBytes();
    var line =
        '${request.method} $path${message ? ' [message]' : ''} -> ${answer.statusCode}';
    if (answer.statusCode >= 400) {
      line += ' ${utf8.decode(bytes, allowMalformed: true)}';
    }
    log.add(line);

    return http.StreamedResponse(
      Stream.value(bytes),
      answer.statusCode,
      contentLength: bytes.length,
      request: answer.request,
      headers: answer.headers,
      isRedirect: answer.isRedirect,
      persistentConnection: answer.persistentConnection,
      reasonPhrase: answer.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();

  /// Lines that contain a message.
  List<String> get messageLog =>
      log.where((l) => l.contains('[message]')).toList();

  /// Whether any recorded body contains the given text.
  bool carried(String text) => bodies.any((b) => b.contains(text));
}

/// A client signed in as [live] whose requests all go through [host].
/// If the app wraps its HTTP client in main.dart (Retry-After, time limits),
/// wrap [host] the same way here.
Future<SupabaseClient> doorSignedIn(SupabaseClient live, DoorHost host) async {
  final c = SupabaseClient(
    _url,
    _key,
    httpClient: SisHttpClient(host),
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  await c.auth.recoverSession(jsonEncode(live.auth.currentSession!.toJson()));
  return c;
}

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sis/data/sis_http_client.dart';

/// One answer the test gives instead of the real server's.
class BusyAnswer {
  const BusyAnswer(
    this.status, {
    this.body = 'busy',
    this.headers = const {},
    this.stored = false,
  });
  final int status;
  final String body;
  final Map<String, String> headers;

  /// The request reaches the real server first; only its answer is lost.
  final bool stored;
}

/// The real local server behind a door that can answer busy, or lose an answer.
class BusyHost extends http.BaseClient {
  final http.Client _inner = http.Client();

  /// Asked for every write (anything but GET and HEAD) to the database or the file storage;
  /// [n] counts the writes of that service from 0. Null: the real server answers.
  BusyAnswer? Function(int n, {required bool files})? script;

  /// While set, every write waits for it before it leaves the phone.
  Future<void>? hold;

  /// When each database write left the phone.
  final databaseWrites = <DateTime>[];

  /// Asked for every POST to '/auth/v1/token' with its grant_type. Null answer: the real server answers.
  BusyAnswer? Function(String grant)? auth;

  /// One entry for every POST to '/auth/v1/token', added before [auth] is asked.
  final authRequests = <({String grant, DateTime at})>[];
  int _fileWrites = 0;

  /// Requests that never got an answer and that the app aborted.
  int aborted = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (request.method == 'POST' && path.startsWith('/auth/v1/token')) {
      final grant = request.url.queryParameters['grant_type'] ?? '';
      authRequests.add((grant: grant, at: DateTime.now()));
      final a = auth?.call(grant);
      return a == null ? _inner.send(request) : _answer(a, request);
    }
    final files = path.startsWith('/storage/v1/');
    final write =
        request.method != 'GET' &&
        request.method != 'HEAD' &&
        (files || path.startsWith('/rest/v1/'));
    if (!write) return _inner.send(request);
    await hold;
    final n = files ? _fileWrites++ : databaseWrites.length;
    if (!files) databaseWrites.add(DateTime.now());
    final busy = script?.call(n, files: files);
    if (busy == null) return _inner.send(request);
    if (busy.status == -1) {
      // Never answers. Ends only when the app itself aborts the request.
      final trigger = request is http.Abortable ? request.abortTrigger : null;
      if (trigger == null) return Completer<http.StreamedResponse>().future;
      await trigger;
      aborted++;
      throw http.RequestAbortedException(request.url);
    }
    if (busy.stored) await (await _inner.send(request)).stream.drain<void>();
    if (busy.status == 0) {
      throw http.ClientException('connection broken (test)', request.url);
    }
    return _answer(busy, request);
  }

  http.StreamedResponse _answer(BusyAnswer a, http.BaseRequest request) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(a.body)),
        a.status,
        headers: {
          'content-type': a.body.startsWith('{')
              ? 'application/json'
              : 'text/plain',
          ...a.headers,
        },
        request: request,
      );

  @override
  void close() => _inner.close();
}

const _url = String.fromEnvironment(
  'SUPABASE_TEST_URL',
  defaultValue: 'http://host.docker.internal:54321',
);

const _key = String.fromEnvironment(
  'SUPABASE_TEST_KEY',
  defaultValue: 'sb_publishable_ACJWlzQHlZjBrEguHvfOxg_3BJgxAaH',
);

/// A client signed in as [live] whose requests all go through [host].
/// If the app wraps its HTTP client in main.dart (Retry-After, time limits),
/// wrap [host] the same way here.
Future<SupabaseClient> busySignedIn(SupabaseClient live, BusyHost host) async {
  final c = SupabaseClient(
    _url,
    _key,
    httpClient: SisHttpClient(host),
    authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit),
  );
  await c.auth.recoverSession(jsonEncode(live.auth.currentSession!.toJson()));
  return c;
}

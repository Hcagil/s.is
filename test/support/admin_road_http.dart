// test/support/admin_road_http.dart
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String pubHex(int byte) => '\\x${byte.toRadixString(16).padLeft(2, '0') * 32}';

/// One server of the admin view (cloud or door): records every call and can stay silent, be slow or fail per function.
class RoadHttp {
  final List<String> calls = []; // function names, e.g. 'admin_view_fetch'
  final List<String> log =
      []; // name plus parameters without key and body bytes
  final Set<String> silent = {}; // functions that never answer
  final Map<String, Duration> slow = {}; // functions that answer after a delay
  final Set<String> failing = {}; // functions that answer an error
  final Map<String, (int, String)> refusing =
      {}; // functions refused with this status and error code
  String?
  silentFrom; // from the first call of this function on, nothing is answered
  bool dead = false;
  bool noOwner = false; // admin_view_state answers no row
  Map<String, Object?> stateExtra =
      {}; // more fields of the admin_view_state row, e.g. computer_age_s
  String Function()? endpointRow; // the answer of admin_view_endpoint
  String phonePub = pubHex(2);
  String? computerPub = pubHex(3);
  int epoch = 7;
  final List<String> keys =
      []; // the key each call came with, same order as [calls]
  final Set<String> refusedKeys = {}; // keys this server refuses (401)
  final Set<String> refusedBearers =
      {}; // sign-in tokens this server finds expired (401)

  final Map<String, List<ScriptedCall>> next = {}; // the fate of the next calls of a function, one entry per call; empty = normal
  bool cut = false; // every call fails at once: the computer cannot be reached
  final List<Map<String, Object?>> rows =
      []; // what the computer sent, for admin_view_fetch: id, epoch, seq, body

  int count(String name) => calls.where((c) => c == name).length;
  SupabaseClient client(String url, String key) =>
      SupabaseClient(url, key, httpClient: MockClient(_handle));
  Future<http.Response> _handle(http.Request req) async {
    final name = req.url.pathSegments.last;
    calls.add(name);
    final key = req.headers['apikey'] ?? '';
    keys.add(key);
    // A call without parameters has an empty body or the text null.
    final decoded = req.body.isEmpty ? null : jsonDecode(req.body);
    final params = decoded is Map<String, dynamic>
        ? decoded
        : <String, dynamic>{};
    final sorted = params.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final logEntry = StringBuffer(name);
    for (final e in sorted) {
      final v = (e.key == 'p_pub' || e.key == 'p_body') ? '#' : e.value;
      logEntry.write(' ${e.key}=$v');
    }
    log.add(logEntry.toString());
    if (name == silentFrom) dead = true;
    if (dead || silent.contains(name)) await Completer<void>().future;
    if (cut) throw http.ClientException('no route', req.url);
    final script = next[name];
    var scriptedError = false;
    if (script != null && script.isNotEmpty) {
      final one = script.removeAt(0);
      if (one.after > Duration.zero) await Future<void>.delayed(one.after);
      switch (one.what) {
        case OneCall.lost:
          await Completer<void>().future;
        case OneCall.broken:
          throw http.ClientException('connection closed', req.url);
        case OneCall.error:
          scriptedError = true;
        case OneCall.ok:
          break;
      }
    }
    final wait = slow[name];
    if (wait != null) await Future<void>.delayed(wait);
    if (scriptedError || failing.contains(name)) {
      return http.Response(
        jsonEncode({
          'code': 'XX000',
          'message': 'x',
          'details': null,
          'hint': null,
        }),
        500,
        headers: {'content-type': 'application/json'},
        request: req,
      );
    }
    final bearer = req.headers['Authorization'] ?? req.headers['authorization'];
    final refusal =
        refusedKeys.contains(key) ||
            (name != 'token' && refusedBearers.contains(bearer))
        ? (401, 'PGRST301')
        : refusing[name];
    if (refusal != null) {
      return http.Response(
        jsonEncode({
          'code': refusal.$2,
          'message': 'refused',
          'details': null,
          'hint': null,
        }),
        refusal.$1,
        headers: {'content-type': 'application/json'},
        request: req,
      );
    }
    final body = switch (name) {
      'admin_view_state' when noOwner => '[]',
      'admin_view_state' => jsonEncode([
        {
          'epoch': epoch,
          'phone_pub': phonePub,
          'computer_pub': computerPub,
          ...stateExtra,
        },
      ]),
      'admin_view_set_phone_key' => (() {
        phonePub = params['p_pub'] as String;
        return '$epoch';
      })(),
      'admin_view_send' => '1',
      'admin_view_fetch' => jsonEncode([
        for (final row in rows)
          if ((row['id']! as int) >
              (params.values.whereType<int>().firstOrNull ?? 0))
            row,
      ]),
      'admin_view_endpoint' => endpointRow?.call() ?? '[]',
      'token' => jsonEncode({
        'access_token': 'renewed-token',
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'renewed-refresh',
        'user': {
          'id': '00000000-0000-0000-0000-000000000001',
          'app_metadata': {},
          'user_metadata': {},
          'aud': 'authenticated',
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
      _ => '[]',
    };
    return http.Response(
      body,
      200,
      headers: {'content-type': 'application/json'},
      request: req,
    );
  }
}

/// What happens to one single call.
enum OneCall { ok, lost, broken, error }

/// The answer of one single call: [what] happens [after] this time.
typedef ScriptedCall = ({Duration after, OneCall what});

const ScriptedCall lostCall = (after: Duration.zero, what: OneCall.lost);
const ScriptedCall brokenCall = (after: Duration.zero, what: OneCall.broken);
const ScriptedCall errorCall = (after: Duration.zero, what: OneCall.error);
ScriptedCall lateCall(Duration after) => (after: after, what: OneCall.ok);

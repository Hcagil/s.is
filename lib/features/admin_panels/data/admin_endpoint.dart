import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/crypto/rust/api/admin_view_crypto.dart' as crypto;
import 'admin_key_store.dart';

/// Opens the sealed note that carries the direct door.
///
/// Returns null (never throws) on anything wrong.
AdminEndpoint? openAdminEndpoint({
  required AdminKeys keys,
  required int epoch,
  required int seq,
  required List<int> wire,
  required int nowSec,
}) {
  final pinned = keys.pinned;
  if (pinned == null) return null;

  if (seq <= 0 || seq - nowSec > 600) return null;

  Uint8List plain;
  try {
    plain = crypto.adminViewOpen(
      mySecret: keys.secret,
      peerPublic: pinned,
      dir: 2,
      epoch: epoch,
      seq: BigInt.from(seq),
      wire: wire,
    );
  } catch (_) {
    return null;
  }

  final Map<String, dynamic> data;
  try {
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map<String, dynamic>) return null;
    data = decoded;
  } catch (_) {
    return null;
  }

  if (data['v'] != 1) return null;
  if (data['k'] != 'endpoint') return null;
  final u = data['u'];
  if (u is! String || u.isEmpty) return null;
  final x = data['x'];
  if (x is! String || x.isEmpty) return null;
  final t = data['t'];
  if (t is! int) return null;

  final uri = Uri.tryParse(u);
  if (uri == null) return null;
  if (uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty) return null;
  if (uri.hasQuery || uri.query.isNotEmpty) return null;
  if (uri.hasFragment || uri.fragment.isNotEmpty) return null;

  // The computer issues 24 h tokens; refuse anything over 48 h ahead.
  if (t <= nowSec || t > nowSec + 48 * 3600) return null;

  final cleanUrl = u.replaceAll(RegExp(r'/+$'), '');

  return AdminEndpoint(
    url: cleanUrl,
    token: x,
    exp: t,
    issued: seq,
    epoch: epoch,
  );
}

/// A client for the private tunnel: schema panels, the endpoint token is the bearer
/// (no sign-in on this client; its `auth` must never be used).
SupabaseClient buildTunnelClient(AdminEndpoint e) {
  return SupabaseClient(
    e.url,
    e.token,
    postgrestOptions: const PostgrestClientOptions(schema: 'panels'),
    accessToken: () async => e.token,
  );
}

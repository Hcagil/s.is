import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/admin_panels_repository.dart';
import 'admin_bytes.dart';
import 'admin_endpoint.dart';
import 'admin_key_store.dart';
import 'supabase_admin_panels_repository.dart';

/// What one probe of the direct door found.
enum AdminProbe { ok, unauthorized, down }

/// What the switching classes need from the direct rail (so a test can fake it).
abstract interface class AdminDirectRail {
  AdminRail get rail;
  SupabaseClient? get client;
  AdminPanelsRepository? get repo;
  AdminEndpoint? get endpoint;
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  });
  Future<bool> savedRailDiffers(AdminRail rail);
  Future<void> reset();
}

final class AdminTunnel implements AdminDirectRail {
  AdminTunnel(
    this._keys, {
    this._timeout = const Duration(seconds: 3),
    int Function()? nowSec,
    SupabaseClient Function(AdminEndpoint)? build,
  }) : _nowSec = nowSec ?? _defaultNow,
       _build = build ?? buildTunnelClient;

  static int _defaultNow() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  final AdminKeyStore _keys;
  final Duration _timeout;
  final int Function() _nowSec;
  final SupabaseClient Function(AdminEndpoint) _build;

  AdminRail _rail = AdminRail.cloud;
  SupabaseClient? _client;
  SupabaseAdminPanelsRepository? _repo;
  AdminEndpoint? _endpoint;

  /// The rail chosen by the last [choose]; cloud until then.
  @override
  AdminRail get rail => _rail;

  /// The direct client, only while the rail is direct.
  @override
  SupabaseClient? get client => _rail == AdminRail.direct ? _client : null;

  /// The repository on the direct client, only while the rail is direct.
  @override
  AdminPanelsRepository? get repo => _rail == AdminRail.direct ? _repo : null;

  /// The endpoint in use, only while the rail is direct.
  @override
  AdminEndpoint? get endpoint => _rail == AdminRail.direct ? _endpoint : null;

  @override
  Future<AdminRail> choose(
    AdminStatus cloud, {
    required Future<void> Function() rereadEndpoint,
  }) async {
    if (cloud.phase != AdminLinkPhase.linked) {
      await reset();
      return cloud.rail;
    }

    final keys = await _keys.load();
    final ep = keys?.endpoint;
    final now = _nowSec();

    if (keys == null ||
        keys.pinned == null ||
        ep == null ||
        ep.epoch != cloud.epoch ||
        ep.exp <= now + 60) {
      await reset();
      return AdminRail.cloud;
    }

    var r = await _probe(ep, keys, cloud.epoch);

    if (r == AdminProbe.unauthorized) {
      await rereadEndpoint();
      final keys2 = await _keys.load();
      final ep2 = keys2?.endpoint;
      if (ep2 == null ||
          keys2 == null ||
          ep2.epoch != cloud.epoch ||
          ep2.exp <= _nowSec() + 60) {
        await reset();
        return AdminRail.cloud;
      }
      r = await _probe(ep2, keys2, cloud.epoch);
      // Use ep2 for the rest of this block
      if (r == AdminProbe.ok) {
        await _ensureClientAndRepo(ep2);
        _rail = AdminRail.direct;
        _endpoint = ep2;
        return AdminRail.direct;
      }
      await reset();
      return AdminRail.cloud;
    }

    if (r == AdminProbe.ok) {
      await _ensureClientAndRepo(ep);
      _rail = AdminRail.direct;
      _endpoint = ep;
      return AdminRail.direct;
    }

    await reset();
    return AdminRail.cloud;
  }

  /// True when the down numbers saved last belong to the other rail than [rail].
  @override
  Future<bool> savedRailDiffers(AdminRail rail) async {
    final k = await _keys.load();
    return k != null && k.directRail != (rail == AdminRail.direct);
  }

  @override
  Future<void> reset() async {
    final oldClient = _client;
    _rail = AdminRail.cloud;
    _client = null;
    _repo = null;
    _endpoint = null;
    if (oldClient != null) {
      try {
        await oldClient.dispose();
      } catch (_) {}
    }
  }

  Future<void> _ensureClientAndRepo(AdminEndpoint ep) async {
    if (_client != null &&
        _repo != null &&
        _endpoint != null &&
        _endpoint!.url == ep.url &&
        _endpoint!.token == ep.token) {
      return;
    }

    final oldClient = _client;
    final newClient = _build(ep);
    _client = newClient;
    _repo = SupabaseAdminPanelsRepository(
      newClient,
      _keys,
      rail: AdminRail.direct,
      nowSec: _nowSec,
    );
    _endpoint = ep;

    if (oldClient != null) {
      unawaited(oldClient.dispose());
    }
  }

  Future<AdminProbe> _probe(AdminEndpoint ep, AdminKeys keys, int epoch) async {
    final client = _clientForProbe(ep);
    try {
      Future<List<dynamic>> f() async =>
          await client.rpc('admin_view_state') as List<dynamic>;
      final result = await f().timeout(_timeout);

      if (result.isEmpty) {
        return AdminProbe.down;
      }

      final row = result.first as Map<String, dynamic>;
      final rowEpoch = row['epoch'] as int?;
      final phonePub = byteaBytes(row['phone_pub']);
      final computerPub = byteaBytes(row['computer_pub']);

      if (rowEpoch != epoch) {
        return AdminProbe.down;
      }
      if (!sameBytes(phonePub, keys.public)) {
        return AdminProbe.down;
      }
      if (!sameBytes(computerPub, keys.pinned)) {
        return AdminProbe.down;
      }

      return AdminProbe.ok;
    } on PostgrestException catch (e) {
      final code = e.code;
      if (code == '42501' || (code != null && code.startsWith('PGRST30'))) {
        return AdminProbe.unauthorized;
      }
      return AdminProbe.down;
    } catch (_) {
      return AdminProbe.down;
    }
  }

  SupabaseClient _clientForProbe(AdminEndpoint ep) {
    if (_client != null &&
        _endpoint != null &&
        _endpoint!.url == ep.url &&
        _endpoint!.token == ep.token) {
      return _client!;
    }
    final newClient = _build(ep);
    // We keep this client as the current one even before the result is known
    // to avoid race conditions if another probe happens concurrently for the same endpoint.
    // Note: This mutates state without setting rail, as per instructions.
    if (_client != null) {
      unawaited(_client!.dispose());
    }
    _client = newClient;
    _repo = null;
    _endpoint = ep;
    return newClient;
  }
}

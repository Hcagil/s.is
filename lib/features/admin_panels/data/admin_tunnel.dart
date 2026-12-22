import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/admin_panels_repository.dart';
import 'admin_bytes.dart';
import 'admin_endpoint.dart';
import 'admin_key_store.dart';
import 'supabase_admin_panels_repository.dart';

export 'admin_cloud_repository.dart';

/// What one probe of the direct door found.
enum AdminProbe { ok, unauthorized, down, wrong }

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

  /// Leaves the direct road but keeps the wait after a stalled fetch.
  Future<void> drop();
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
  int _generation = 0;

  /// Counts [reset] calls (forget, unlink, wipe): a late fetch timeout from before one is ignored.
  int _resets = 0;

  /// The door of the last counted failure and when it was (seconds).
  AdminEndpoint? _failedDoor;
  int _failedAt = 0;

  /// Start numbers of the probes: the last started, and the newest that succeeded.
  int _probes = 0;
  int _lastGood = 0;

  /// The door that refused or did not answer, and until when (seconds) it is left alone.
  AdminEndpoint? _stalled;
  int _stalledUntil = 0;

  /// How long a door that refused or did not answer is left alone.
  static const _stallSeconds = 300;

  /// Drops [_stalled] from memory when its wait is over.
  Timer? _stallTimer;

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

    final generation = _generation;
    final keys = await _keys.load();
    final ep = keys?.endpoint;
    final now = _nowSec();

    if (keys == null || keys.pinned == null) {
      await reset();
      return AdminRail.cloud;
    }
    if (ep == null || ep.epoch != cloud.epoch || ep.exp <= now + 60) {
      _forgetStall();
      await drop();
      return AdminRail.cloud;
    }

    // A wipe during the key read: no client is built with the old token.
    if (generation != _generation) return AdminRail.cloud;
    final stalled = _stalled;
    if (stalled != null &&
        stalled.url == ep.url &&
        stalled.token == ep.token &&
        now < _stalledUntil) {
      await drop();
      return AdminRail.cloud;
    }

    final started = ++_probes;
    var probe = await _probe(ep, keys, cloud.epoch);
    // On the direct road one lost check is not enough: the first failure is tried once more.
    if (probe.$1 == AdminProbe.down &&
        generation == _generation &&
        _lastGood < started &&
        _onDoor(ep) &&
        !_countFailure(ep)) {
      probe = await _probe(ep, keys, cloud.epoch, probe.$2);
    }
    final r = probe.$1;
    final client = probe.$2;

    if (r == AdminProbe.unauthorized) {
      await rereadEndpoint();
      final keys2 = await _keys.load();
      final ep2 = keys2?.endpoint;
      if (keys2 == null) {
        _discard(client);
        await reset();
        return AdminRail.cloud;
      }
      if (ep2 == null ||
          ep2.epoch != cloud.epoch ||
          ep2.exp <= _nowSec() + 60) {
        _forgetStall();
        _discard(client);
        await drop();
        return AdminRail.cloud;
      }
      if (generation != _generation) {
        _discard(client);
        return AdminRail.cloud;
      }
      // The same door: one client is enough.
      final sameDoor = ep2.url == ep.url && ep2.token == ep.token;
      if (!sameDoor) _discard(client);
      final again = ++_probes;
      final probe2 = await _probe(
        ep2,
        keys2,
        cloud.epoch,
        sameDoor ? client : null,
      );
      // A refused key is not tried over and over.
      if (probe2.$1 == AdminProbe.unauthorized && generation == _generation) {
        _stall(ep2);
      }
      return _finish(probe2.$1, ep2, probe2.$2, generation, again);
    }

    return _finish(r, ep, client, generation, started);
  }

  /// Ends one probe: the direct road on success, else the cloud. A reset or drop meanwhile wins.
  Future<AdminRail> _finish(
    AdminProbe r,
    AdminEndpoint ep,
    SupabaseClient client,
    int generation,
    int started,
  ) async {
    if (generation != _generation) {
      _discard(client);
      return AdminRail.cloud;
    }
    if (r == AdminProbe.ok) {
      if (started > _lastGood) _lastGood = started;
      _adopt(ep, client);
      return AdminRail.direct;
    }
    _discard(client);
    // A check that started before a good one says nothing new.
    if (r == AdminProbe.down && _lastGood > started) return _rail;
    await drop();
    return AdminRail.cloud;
  }

  void _forgetStall() {
    _stallTimer?.cancel();
    _stallTimer = null;
    _stalled = null;
  }

  /// True while the direct road uses the door [ep].
  bool _onDoor(AdminEndpoint ep) =>
      _rail == AdminRail.direct &&
      _endpoint?.url == ep.url &&
      _endpoint?.token == ep.token;

  /// Counts one failure of door [ep]; true when the one before is less than [_stallSeconds] old.
  bool _countFailure(AdminEndpoint ep) {
    final now = _nowSec();
    final again =
        _failedDoor?.url == ep.url &&
        _failedDoor?.token == ep.token &&
        now - _failedAt < _stallSeconds;
    _failedDoor = ep;
    _failedAt = now;
    return again;
  }

  /// Leaves door [ep] alone for [_stallSeconds].
  void _stall(AdminEndpoint ep) {
    _stalled = ep;
    _stalledUntil = _nowSec() + _stallSeconds;
    _stallTimer?.cancel();
    _stallTimer = Timer(const Duration(seconds: _stallSeconds), _forgetStall);
  }

  /// True when the down numbers saved last belong to the other rail than [rail].
  @override
  Future<bool> savedRailDiffers(AdminRail rail) async {
    final k = await _keys.load();
    return k != null && k.directRail != (rail == AdminRail.direct);
  }

  @override
  Future<void> reset() async {
    _resets++;
    _failedDoor = null;
    _forgetStall();
    await drop();
  }

  @override
  Future<void> drop() async {
    _generation++;
    final oldClient = _client;
    _rail = AdminRail.cloud;
    _client = null;
    _repo = null;
    _endpoint = null;
    if (oldClient != null) _discard(oldClient);
  }

  void _adopt(AdminEndpoint ep, SupabaseClient client) {
    if (_repo != null &&
        _endpoint?.url == ep.url &&
        _endpoint?.token == ep.token) {
      // Same door already in use, maybe by a pass in flight: keep its client.
      _discard(client);
    } else {
      final old = _client;
      _client = client;
      final resets = _resets;
      _repo = SupabaseAdminPanelsRepository(
        client,
        _keys,
        rail: AdminRail.direct,
        nowSec: _nowSec,
        onRoadFailed: ({required bool refused}) {
          // Forgotten since: the old door and token must not come back into memory.
          if (resets != _resets) return;
          // One lost call is not enough; a refused key is.
          final again = _countFailure(ep);
          if (!refused && !again) return;
          _stall(ep);
          // Leave at once: the next message goes by the cloud. Not when another door is in use by now.
          if (_endpoint?.url == ep.url && _endpoint?.token == ep.token) {
            unawaited(drop());
          }
        },
      );
      if (old != null) _discard(old);
    }
    _endpoint = ep;
    _rail = AdminRail.direct;
  }

  void _discard(SupabaseClient c) {
    if (!identical(c, _client)) {
      unawaited(c.dispose().catchError((Object _) {}));
    }
  }

  Future<(AdminProbe, SupabaseClient)> _probe(
    AdminEndpoint ep,
    AdminKeys keys,
    int epoch, [
    SupabaseClient? reuse,
  ]) async {
    final client = reuse ?? _clientForProbe(ep);
    try {
      Future<List<dynamic>> f() async =>
          await client.rpc('admin_view_state') as List<dynamic>;
      final result = await f().timeout(_timeout);

      if (result.isEmpty) {
        return (AdminProbe.down, client);
      }

      final row = result.first as Map<String, dynamic>;
      final rowEpoch = row['epoch'] as int?;
      final phonePub = byteaBytes(row['phone_pub']);
      final computerPub = byteaBytes(row['computer_pub']);

      if (rowEpoch != epoch) {
        return (AdminProbe.wrong, client);
      }
      if (!sameBytes(phonePub, keys.public)) {
        return (AdminProbe.wrong, client);
      }
      if (!sameBytes(computerPub, keys.pinned)) {
        return (AdminProbe.wrong, client);
      }

      return (AdminProbe.ok, client);
    } on PostgrestException catch (e) {
      final code = e.code;
      if (code == '42501' || (code != null && code.startsWith('PGRST30'))) {
        return (AdminProbe.unauthorized, client);
      }
      return (AdminProbe.down, client);
    } catch (_) {
      return (AdminProbe.down, client);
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
    return newClient;
  }
}

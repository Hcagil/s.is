import 'dart:async';
import 'dart:io' show SocketException, TlsException;
import 'dart:math';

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

/// The computer's sign of life as the direct door last told it.
abstract interface class AdminAgeRail {
  /// Seconds since the computer last worked; null = unknown.
  int? get computerAgeSec;
}

final class AdminTunnel
    implements AdminDirectRail, AdminAgeRail, AdminRestable, AdminMissRail {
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

  /// The door of the last counted failure.
  AdminEndpoint? _failedDoor;

  /// When that failure was (seconds; null: nothing to add to) and its place in the start order.
  int? _failedAt;
  int _failedSeq = 0;

  int? _computerAgeSec;

  /// One start order for checks, calls and failures; [_lastGood] is the newest check that succeeded.
  int _seq = 0;
  int _lastGood = 0;

  /// How often the road was left without a successful direct call in between.
  int _leaves = 0;

  /// A send was refused since the last good send: only a good send resets [_leaves].
  bool _refusedSend = false;

  /// The door that refused or did not answer, and until when (seconds) it is left alone.
  AdminEndpoint? _stalled;
  int _stalledUntil = 0;

  /// A second failure counts only this long after the first.
  static const _windowSeconds = 300;

  AdminDirectMiss? _miss;
  AdminDirectWhy _probeWhy = AdminDirectWhy.noAnswer;

  /// The last 20 failed tries, newest last; memory only.
  final List<AdminTry> _tries = [];
  List<AdminTry> get tries => List.unmodifiable(_tries);

  /// Only kinds and numbers: an error's message names the computer.
  void _tried(AdminTryStep step, {int ms = 0, Object? error, int? number}) {
    _tries.add(
      AdminTry(
        step,
        DateTime.fromMillisecondsSinceEpoch(_nowSec() * 1000),
        ms: ms,
        error: error?.runtimeType.toString(),
        number: number,
      ),
    );
    if (_tries.length > 20) _tries.removeAt(0);
  }

  @override
  AdminDirectMiss? get directMiss {
    final miss = _miss;
    if (_rail == AdminRail.direct || miss == null) return null;
    return AdminDirectMiss(miss.why, miss.at, lastTry: _tries.lastOrNull);
  }

  void _note(AdminDirectWhy why, {DateTime? at}) => _miss = AdminDirectMiss(
    why,
    at ?? DateTime.fromMillisecondsSinceEpoch(_nowSec() * 1000),
  );

  /// How long a door that refused or did not answer is left alone, longer each time.
  static const _waits = [30, 60, 120, 300];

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
  int? get computerAgeSec => _computerAgeSec;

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
      _tried(AdminTryStep.noKey);
      _note(AdminDirectWhy.noKey);
      return AdminRail.cloud;
    }
    if (ep == null || ep.epoch != cloud.epoch || ep.exp <= now + 60) {
      _forgetStall();
      _tried(
        ep != null && ep.epoch == cloud.epoch
            ? AdminTryStep.expired
            : AdminTryStep.noKey,
      );
      _note(AdminDirectWhy.noKey);
      await drop();
      return AdminRail.cloud;
    }

    // A wipe during the key read: no client is built with the old token.
    if (generation != _generation) return AdminRail.cloud;
    if (_isStalled(ep)) {
      _note(AdminDirectWhy.resting, at: _miss?.at);
      await drop();
      return AdminRail.cloud;
    }

    var started = ++_seq;
    var probe = await _probe(ep, keys, cloud.epoch);
    bool lost() =>
        probe.$1 == AdminProbe.down &&
        generation == _generation &&
        _lastGood < started &&
        _onDoor(ep);
    // On the direct road one lost check is not enough: it is tried once more.
    if (lost()) {
      var second = _countFailure(ep, started);
      if (second == false) {
        started = ++_seq;
        probe = await _probe(ep, keys, cloud.epoch, probe.$2);
        if (lost()) second = _countFailure(ep, started);
      }
      if (lost()) {
        // Running at the first failure: part of the same drop.
        if (second != true) return _rail;
        // Left by checks: no wait, the next good check is the proof that the road works.
        _failedAt = null;
      }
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
        _tried(AdminTryStep.noKey);
        _note(AdminDirectWhy.noKey);
        return AdminRail.cloud;
      }
      if (ep2 == null ||
          ep2.epoch != cloud.epoch ||
          ep2.exp <= _nowSec() + 60) {
        _forgetStall();
        _tried(
          ep2 != null && ep2.epoch == cloud.epoch
              ? AdminTryStep.expired
              : AdminTryStep.noKey,
        );
        _discard(client);
        _note(AdminDirectWhy.noKey);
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
      final again = ++_seq;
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
      return _finish(probe2.$1, ep2, probe2.$2, generation, again, probe2.$3);
    }

    return _finish(r, ep, client, generation, started, probe.$3);
  }

  /// Ends one probe: the direct road on success, else the cloud. A reset or drop meanwhile wins.
  Future<AdminRail> _finish(
    AdminProbe r,
    AdminEndpoint ep,
    SupabaseClient client,
    int generation,
    int started,
    int? age,
  ) async {
    if (generation != _generation) {
      _discard(client);
      return AdminRail.cloud;
    }
    if (r == AdminProbe.ok) {
      // An overtaken check writes nothing, also not the age.
      if (started > _lastGood) {
        _lastGood = started;
        _computerAgeSec = age;
      }
      _miss = null;
      _adopt(ep, client);
      return AdminRail.direct;
    }
    _discard(client);
    // A check that started before a good one says nothing new.
    if (r == AdminProbe.down && _lastGood > started) return _rail;
    _note(_probeWhy);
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

  /// Counts one failure of door [ep] by something that started at [started]: null when it was already running at the failure before (same drop), else true when it is the second.
  bool? _countFailure(AdminEndpoint ep, int started) {
    final same = _failedDoor?.url == ep.url && _failedDoor?.token == ep.token;
    if (same && started < _failedSeq) return null;
    final now = _nowSec();
    final at = _failedAt;
    final second = same && at != null && now - at < _windowSeconds;
    _failedDoor = ep;
    _failedAt = now;
    _failedSeq = ++_seq;
    return second;
  }

  bool _isStalled(AdminEndpoint ep) =>
      _stalled?.url == ep.url &&
      _stalled?.token == ep.token &&
      _nowSec() < _stalledUntil;

  /// Leaves door [ep] alone for a while; after that two new failures are needed again.
  void _stall(AdminEndpoint ep) {
    final wait = _waits[min(_leaves, _waits.length - 1)];
    _leaves++;
    _failedAt = null;
    _stalled = ep;
    _stalledUntil = _nowSec() + wait;
    _stallTimer?.cancel();
    _stallTimer = Timer(Duration(seconds: wait), _forgetStall);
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
    _tries.clear();
    _miss = null;
    _failedDoor = null;
    _failedAt = null;
    _leaves = 0;
    _refusedSend = false;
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
        onCall: ({required bool send}) {
          final started = ++_seq;
          return ({required bool failed, required bool refused}) {
            // Forgotten since: the old door and token must not come back into memory.
            if (resets != _resets) return;
            if (!failed) {
              if (send) _refusedSend = false;
              if (!_refusedSend) _leaves = 0;
              return;
            }
            if (refused && send) _refusedSend = true;
            if (_isStalled(ep)) return;
            // One lost call is not enough; a refused key is.
            final second = _countFailure(ep, started);
            if (!refused && second != true) return;
            _stall(ep);
            // Leave at once: the next message goes by the cloud. Not when another door is in use by now.
            if (_endpoint?.url == ep.url && _endpoint?.token == ep.token) {
              unawaited(drop());
            }
          };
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

  Future<(AdminProbe, SupabaseClient, int?)> _probe(
    AdminEndpoint ep,
    AdminKeys keys,
    int epoch, [
    SupabaseClient? reuse,
  ]) async {
    final client = reuse ?? _clientForProbe(ep);
    final watch = Stopwatch()..start();
    void failed(AdminTryStep step, [Object? error, int? number]) => _tried(
      step,
      ms: watch.elapsedMilliseconds,
      error: error,
      number: number,
    );
    try {
      Future<List<dynamic>> f() async =>
          await client.rpc('admin_view_state') as List<dynamic>;
      final result = await f().timeout(_timeout);

      if (result.isEmpty) {
        _probeWhy = AdminDirectWhy.noAnswer;
        failed(AdminTryStep.connect);
        return (AdminProbe.down, client, null);
      }

      final row = result.first as Map<String, dynamic>;
      final rowEpoch = row['epoch'] as int?;
      final phonePub = byteaBytes(row['phone_pub']);
      final computerPub = byteaBytes(row['computer_pub']);

      if (rowEpoch != epoch ||
          !sameBytes(phonePub, keys.public) ||
          !sameBytes(computerPub, keys.pinned)) {
        _probeWhy = AdminDirectWhy.refused;
        failed(AdminTryStep.refused);
        return (AdminProbe.wrong, client, null);
      }

      final age = switch (row['computer_age_s']) {
        final int s => s,
        _ => null,
      };

      return (AdminProbe.ok, client, age);
    } on PostgrestException catch (e) {
      final code = e.code;
      final number = int.tryParse((code ?? '').replaceAll(RegExp(r'\D'), ''));
      if (code == '42501' || (code != null && code.startsWith('PGRST30'))) {
        _probeWhy = AdminDirectWhy.refused;
        failed(AdminTryStep.refused, e, number);
        return (AdminProbe.unauthorized, client, null);
      }
      _probeWhy = AdminDirectWhy.noAnswer;
      failed(AdminTryStep.connect, e, number);
      return (AdminProbe.down, client, null);
    } catch (e) {
      // By type only: the message of a failed lookup names the host.
      final step = switch (e) {
        SocketException(:final message)
            when message.startsWith('Failed host lookup') =>
          AdminTryStep.name,
        TimeoutException() => AdminTryStep.timeout,
        TlsException() => AdminTryStep.tls,
        _ => AdminTryStep.connect,
      };
      _probeWhy = step == AdminTryStep.name
          ? AdminDirectWhy.name
          : AdminDirectWhy.noAnswer;
      failed(step, e, switch (e) {
        SocketException(:final osError) => osError?.errorCode,
        TlsException(:final osError) => osError?.errorCode,
        _ => null,
      });
      return (AdminProbe.down, client, null);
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

  /// The owner asked for a try now: the door's rest ends. The road itself stays.
  @override
  void endRest() {
    _forgetStall();
    _failedAt = null;
  }
}

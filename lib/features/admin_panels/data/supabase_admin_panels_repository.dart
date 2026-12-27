import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../../../data/crypto/rust/api/admin_view_crypto.dart' as crypto;
import '../domain/admin_answer.dart';
import '../domain/admin_item.dart';
import '../domain/admin_link_phase.dart';
import '../domain/admin_panels_repository.dart';
import 'admin_bytes.dart';
import 'admin_cloud_repository.dart';
import 'admin_endpoint.dart';
import 'admin_key_store.dart';

/// [AdminPanelsRepository] backed by Supabase RPCs.
final class SupabaseAdminPanelsRepository implements AdminCloudRepository {
  SupabaseAdminPanelsRepository(
    this._client,
    this._keys, {
    this._rail = AdminRail.cloud,
    this._onCall,
    int Function()? nowSec,
  }) : _nowSec =
           nowSec ?? (() => DateTime.now().millisecondsSinceEpoch ~/ 1000);

  final SupabaseClient _client;
  final AdminKeyStore _keys;

  /// Which server this client talks to. The direct rail has its own down numbers, never reads the endpoint, and never deletes the key on a refused number.
  final AdminRail _rail;

  /// Called when a send or a fetch starts ([send]: true for a send); what it returns is told how it ended ([refused]: the key was not accepted). Only the direct repository has it.
  final void Function({required bool failed, required bool refused}) Function({
    required bool send,
  })?
  _onCall;
  final int Function() _nowSec;
  DateTime? _endpointAt;

  /// Every read-modify-write of the key record goes through the store's one queue.
  Future<T> _locked<T>(Future<T> Function() body) => _keys.locked(body);

  /// A dead network must not keep the key queue for ever: the call ends as the offline failure.
  static const _netLimit = Duration(seconds: 30);

  Future<dynamic> _rpc(String fn, {Map<String, dynamic>? params}) {
    Future<dynamic> call() async => await _client.rpc(fn, params: params);
    return call().timeout(_netLimit);
  }

  Failure _asFailure(Object e) => switch (e) {
    PostgrestException(:final code) when code == 'RLMT1' =>
      NetworkFailure.localized((s) => s.adminRate, reason: 'rate'),
    // Only the real server says "denied"; a door's 401/403 is a network error.
    PostgrestException(:final code)
        when code == '42501' && _rail == AdminRail.cloud =>
      const DeniedFailure(),
    _ => readableFailure(e, typeOnly: _rail == AdminRail.direct),
  };

  /// A door that refuses the sign-in is final for a new send (the app cannot renew it); a waiting one keeps waiting ('door').
  Failure _sendFailure(Failure f) =>
      _rail == AdminRail.direct &&
          f is NetworkFailure &&
          f.busy == ServerBusy.signInExpired
      ? NetworkFailure.localized((s) => s.failServer, reason: 'door')
      : _rail == AdminRail.direct && f is NetworkFailure && f.offline
      ? NetworkFailure.localized(
          (s) => s.failOffline,
          retryable: true,
          reason: 'silent',
        )
      : f;

  /// A rate limit is no fault of the road.
  void _roadFailed(
    Object e,
    void Function({required bool failed, required bool refused})? end,
  ) {
    if (e is PostgrestException && e.code == 'RLMT1') return;
    end?.call(
      failed: true,
      refused:
          e is DeniedFailure ||
          (e is PostgrestException &&
              (e.code == '42501' || (e.code?.startsWith('PGRST30') ?? false))),
    );
  }

  Future<Result<_ServerState?>> _state([
    void Function(Object)? onFailed,
  ]) async {
    try {
      dynamic raw;
      try {
        raw = await _rpc('admin_view_state');
      } on PostgrestException catch (e) {
        if (_rail != AdminRail.cloud ||
            serverBusy(e) != ServerBusy.signInExpired) {
          rethrow;
        }
        // Only an expired sign-in: renewed once, then the next answer decides.
        await _client.auth.refreshSession().timeout(_netLimit);
        raw = await _rpc('admin_view_state');
      }
      final res = raw as List<dynamic>;
      if (res.isEmpty) return const Ok(null);
      final r = res[0] as Map<String, dynamic>;
      return Ok(
        _ServerState(
          phonePub: byteaBytes(r['phone_pub']),
          computerPub: byteaBytes(r['computer_pub']),
          epoch: r['epoch'] as int,
        ),
      );
    } on PostgrestException catch (e) {
      onFailed?.call(e);
      return Err(_asFailure(e));
    } catch (e) {
      onFailed?.call(e);
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<AdminStatus?>> status() => _status(held: false);

  Future<Result<AdminStatus?>> _status({
    required bool held,
    void Function(Object)? onFailed,
  }) async {
    // A wiped phone sends nothing with the direct door's token, even from a pass that still holds this repository.
    if (_rail == AdminRail.direct && await _keys.load() == null) {
      return const Ok(null);
    }
    final s = await _state(onFailed);
    switch (s) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        if (value == null) return const Ok(null);
        try {
          var k = await _keys.load();
          // Already-linked owners: tell the server once (same key, idempotent) so owner_uid fills. Cloud only: ownerSet is one flag, and the cloud is the server that must know.
          if (_rail == AdminRail.cloud &&
              k != null &&
              k.published &&
              !k.ownerSet &&
              sameBytes(value.phonePub, k.public)) {
            try {
              await _rpc(
                'admin_view_set_phone_key',
                params: {'p_pub': byteaParam(k.public)},
              );
              // Re-read under the queue: a send may have moved the counters during the call.
              Future<AdminKeys?> step() async {
                final cur = await _keys.load();
                // Forgotten meanwhile: stays forgotten.
                if (cur == null) return null;
                final next = cur.copyWith(ownerSet: true);
                await _keys.save(next);
                return next;
              }

              k = held ? await step() : await _locked<AdminKeys?>(step);
            } catch (_) {} // tried again at the next status
          }
          final computer = value.computerPub;
          final phase = linkPhase(
            ownKeyOnServer:
                k != null && k.published && sameBytes(value.phonePub, k.public),
            computerKeyPresent: computer != null,
            hasPin: k?.pinned != null,
            pinMatches: sameBytes(k?.pinned, computer),
          );
          if (_rail == AdminRail.cloud && phase == AdminLinkPhase.linked) {
            await _refreshEndpoint(held: held);
          }
          final showCode =
              (phase == AdminLinkPhase.confirm ||
                  phase == AdminLinkPhase.changed) &&
              k != null &&
              computer != null;
          final code = showCode
              ? crypto.adminViewCode(
                  phonePublic: k.public,
                  computerPublic: computer,
                )
              : null;
          return Ok(AdminStatus(phase, code: code, epoch: value.epoch));
        } catch (e) {
          return Err(readableFailure(e, typeOnly: _rail == AdminRail.direct));
        }
    }
  }

  /// Reads the sealed direct door from the cloud and keeps it in the key store (at most every 10 minutes unless [force]). A missing door clears the stored one. Never throws: the direct way is optional.
  @override
  Future<void> refreshEndpoint({bool force = false}) =>
      _refreshEndpoint(force: force, held: false);

  /// [held]: the caller already runs inside the key queue (it is not re-entrant).
  Future<void> _refreshEndpoint({
    bool force = false,
    required bool held,
  }) async {
    if (_rail != AdminRail.cloud) return;
    final last = _endpointAt;
    final now = DateTime.now();
    if (!force &&
        last != null &&
        now.difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _endpointAt = now;
    try {
      final res = await _rpc('admin_view_endpoint') as List<dynamic>;
      // No key record: nothing to do, and the queue is skipped.
      if (await _keys.load() == null) return;
      Future<void> step() async {
        final k = await _keys.load(); // re-read under the queue: a forget wins
        if (k == null) return;
        if (res.isEmpty) {
          if (k.endpoint != null) {
            await _keys.save(k.copyWith(clearEndpoint: true));
          }
          return;
        }
        final r = res[0] as Map<String, dynamic>;
        final wire = byteaBytes(r['body']);
        final epoch = r['epoch'] as int;
        final seq = r['seq'] as int;
        if (wire == null) return;
        final opened = openAdminEndpoint(
          keys: k,
          epoch: epoch,
          seq: seq,
          wire: wire,
          nowSec: _nowSec(),
        );
        if (opened == null) return;
        final old = k.endpoint;
        // A sealed note never goes back in time within one epoch.
        if (old != null &&
            old.epoch == opened.epoch &&
            opened.issued < old.issued) {
          return;
        }
        await _keys.save(k.copyWith(endpoint: opened));
      }

      if (held) {
        await step();
      } else {
        await _locked(step);
      }
    } catch (_) {
      // The direct way is optional: the cloud way keeps working.
    }
  }

  @override
  Future<Result<AdminStatus>> startLink() => _locked(_startLinkBody);

  Future<Result<AdminStatus>> _startLinkBody() async {
    try {
      var k = await _keys.load();
      if (k == null) {
        final pair = crypto.adminViewGenerateKeypair();
        k = AdminKeys(secret: pair.secret, public: pair.public);
        await _keys.save(k);
      }

      final s = await _state();
      switch (s) {
        case Err(:final failure):
          return Err(failure);
        case Ok(:final value):
          if (value == null) return const Err(DeniedFailure());

          if (!k.published || !sameBytes(value.phonePub, k.public)) {
            final epoch = await _rpc(
              'admin_view_set_phone_key',
              params: {'p_pub': byteaParam(k.public)},
            ) as int;
            await _keys.save(
              k.withoutPin().copyWith(
                published: true,
                ownerSet: true,
                upEpoch: epoch,
                upSeq: 0,
                downEpoch: epoch,
                downSeq: 0,
              ),
            );
          }

          final r = await _status(held: true);
          switch (r) {
            case Err(:final failure):
              return Err(failure);
            case Ok(value: final status):
              if (status == null) return const Err(DeniedFailure());
              return Ok(status);
          }
      }
    } on PostgrestException catch (e) {
      return Err(_asFailure(e));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) =>
      _locked(() => _confirmLinkBody(shownCode));

  Future<Result<AdminStatus>> _confirmLinkBody(String shownCode) async {
    try {
      final k = await _keys.load();
      if (k == null) return const Err(DeniedFailure());

      final s = await _state();
      switch (s) {
        case Err(:final failure):
          return Err(failure);
        case Ok(value: final serverState):
          if (serverState == null || serverState.computerPub == null) {
            return const Err(DeniedFailure());
          }
          final pin =
              crypto.adminViewCode(
                phonePublic: k.public,
                computerPublic: serverState.computerPub!,
              ) ==
              shownCode;
          if (pin) {
            await _keys.save(
              k.copyWith(
                pinned: serverState.computerPub,
                pinnedEpoch: serverState.epoch,
              ),
            );
          }
          final r = await _status(held: true);
          switch (r) {
            case Err(:final failure):
              return Err(failure);
            case Ok(value: final st):
              if (st == null) return const Err(DeniedFailure());
              if (!pin) {
                return Ok(
                  AdminStatus(
                    AdminLinkPhase.changed,
                    code: st.code,
                    epoch: st.epoch,
                  ),
                );
              }
              return Ok(st);
          }
      }
    } on PostgrestException catch (e) {
      return Err(_asFailure(e));
    } catch (e) {
      return Err(_asFailure(e));
    }
  }

  /// The keys and the epoch, only while the link is confirmed and the pinned
  /// computer key is still the one on the server.
  Future<Result<(AdminKeys, int)>> _requireLinked({
    required bool held,
    void Function(Object)? onFailed,
  }) async {
    final r = await _status(held: held, onFailed: onFailed);
    switch (r) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: final st):
        if (st == null || st.phase != AdminLinkPhase.linked) {
          // The door itself says "not linked": the cloud decides that, so leave the road.
          onFailed?.call(const DeniedFailure());
          return const Err(DeniedFailure());
        }
        final k = await _keys.load();
        if (k == null || k.pinned == null) return const Err(DeniedFailure());
        return Ok((k, st.epoch));
    }
  }

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) async {
    final end = _onCall?.call(send: false);
    final linked = await _requireLinked(
      held: false,
      onFailed: (e) => _roadFailed(e, end),
    );
    switch (linked) {
      case Err(:final failure):
        return Err(failure);
      case Ok(value: final pair):
        final (k, _) = pair;
        try {
          Future<dynamic> request() async => await _client.rpc(
            'admin_view_fetch',
            params: {'p_after_id': afterId},
          );
          // The server keeps 20 down rows (at most about 2.6 MB); the cloud has no way behind it, so it gets 180 s.
          final res = await request().timeout(
            _rail == AdminRail.direct ? _netLimit * 2 : _netLimit * 6,
          ) as List<dynamic>;
          final rows = <AdminRow>[];
          for (final row in res) {
            final r = row as Map<String, dynamic>;
            final id = r['id'] as int;
            final e = r['epoch'] as int;
            final seq = r['seq'] as int;
            final body = byteaBytes(r['body']);
            AdminDown? m;
            if (body != null) {
              try {
                final plain = crypto.adminViewOpen(
                  mySecret: k.secret,
                  peerPublic: k.pinned!,
                  dir: 0,
                  epoch: e,
                  seq: BigInt.from(seq),
                  wire: body,
                );
                m = parseDown(utf8.decode(plain));
              } catch (_) {
                m = null;
              }
            }
            rows.add(AdminRow(id: id, epoch: e, seq: seq, message: m));
          }
          end?.call(failed: false, refused: false);
          return Ok(rows);
        } catch (e) {
          _roadFailed(e, end);
          return Err(_asFailure(e));
        }
    }
  }

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) =>
      _locked(() => _sendBody(message));

  Future<Result<AdminSentRef?>> _sendBody(Map<String, Object?> message) async {
    final end = _onCall?.call(send: true);
    final linked = await _requireLinked(
      held: true,
      onFailed: (e) => _roadFailed(e, end),
    );
    switch (linked) {
      case Err(:final failure):
        return Err(_sendFailure(failure));
      case Ok(value: final pair):
        final (k, epoch) = pair;
        try {
          final seq = (k.upEpoch == epoch ? k.upSeq : 0) + 1;
          // Saved first: a sequence number is never reused, even when the send fails.
          await _keys.save(k.copyWith(upEpoch: epoch, upSeq: seq));
          final wire = crypto.adminViewSeal(
            mySecret: k.secret,
            peerPublic: k.pinned!,
            dir: 1,
            epoch: epoch,
            seq: BigInt.from(seq),
            plaintext: utf8.encode(jsonEncode(message)),
          );
          try {
            await _rpc(
              'admin_view_send',
              params: {
                'p_epoch': epoch,
                'p_seq': seq,
                'p_body': byteaParam(wire),
                // Read marks have their own server limit; everything else counts as 'other'.
                'p_kind': message['kind'] == 'read' ? 'read' : 'other',
              },
            );
          } catch (e) {
            // Its result may be unknown: it is never sent again by itself.
            _roadFailed(e, end);
            rethrow;
          }
          end?.call(failed: false, refused: false);
          return Ok(AdminSentRef(epoch, seq));
        } on PostgrestException catch (e) {
          // 22023 = the server refused our sequence or epoch; delete our key unless only the computer side changed.
          if (e.code == '22023') {
            if (_rail == AdminRail.direct) return Err(_asFailure(e));
            final s = await _state();
            // State unknown: keep the key.
            if (s case Err(:final failure)) return Err(failure);
            if (s case Ok(value: final v?)
                when sameBytes(v.phonePub, k.public) &&
                    (v.epoch != epoch || !sameBytes(v.computerPub, k.pinned))) {
              return const Err(DeniedFailure());
            }
            await _keys.delete();
            return const Err(DeniedFailure());
          }
          return Err(_sendFailure(_asFailure(e)));
        } catch (e) {
          return Err(_sendFailure(_asFailure(e)));
        }
    }
  }

  @override
  Future<int> lastDownSeq(int epoch) async {
    final k = await _keys.load();
    if (k == null) return 0;
    if (_rail == AdminRail.direct) {
      return k.localDownEpoch == epoch ? k.localDownSeq : 0;
    }
    return k.downEpoch == epoch ? k.downSeq : 0;
  }

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) =>
      _locked(() => _saveLastDownSeqBody(epoch, seq));

  Future<void> _saveLastDownSeqBody(int epoch, int seq) async {
    final k = await _keys.load();
    if (k == null) return;
    if (_rail == AdminRail.direct) {
      if (k.localDownEpoch != epoch || seq > k.localDownSeq || !k.directRail) {
        await _keys.save(
          k.copyWith(
            localDownEpoch: epoch,
            localDownSeq: seq > k.localDownSeq || k.localDownEpoch != epoch
                ? seq
                : k.localDownSeq,
            directRail: true,
          ),
        );
      }
      return;
    }
    if (k.downEpoch != epoch || seq > k.downSeq || k.directRail) {
      await _keys.save(
        k.copyWith(
          downEpoch: epoch,
          downSeq: seq > k.downSeq || k.downEpoch != epoch ? seq : k.downSeq,
          directRail: false,
        ),
      );
    }
  }

  @override
  Future<void> forget() => _locked(_keys.delete);
}

final class _ServerState {
  const _ServerState({
    required this.phonePub,
    required this.computerPub,
    required this.epoch,
  });
  final List<int>? phonePub;
  final List<int>? computerPub;
  final int epoch;
}

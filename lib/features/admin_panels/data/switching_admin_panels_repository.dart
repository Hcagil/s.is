import 'dart:async';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../domain/admin_panels_repository.dart';
import '../domain/admin_answer.dart';
import 'admin_queue.dart';
import 'admin_tunnel.dart';

/// The cloud did not answer, failed (5xx) or asked to come back (429). Everything else is a refusal.
bool _silent(Failure f) =>
    f is NetworkFailure &&
    (f.offline || f.busy == ServerBusy.fault || f.busy == ServerBusy.later);

/// A cloud status with no answer for this long counts as failed; the call itself runs on.
const adminCloudStatusWait = Duration(seconds: 10);

/// Switches between tunnel (direct) and cloud repositories.
/// Tunnel is chosen once per [status] call; cloud is the fallback.
/// A call is never repeated on the other rail by itself; a waiting message's retry may ask for the cloud.
final class SwitchingAdminPanelsRepository
    implements
        AdminPanelsRepository,
        AdminRestable,
        AdminMissRail,
        AdminOtherRoad {
  SwitchingAdminPanelsRepository(this._cloud, this._tunnel);

  final AdminCloudRepository _cloud;
  final AdminDirectRail _tunnel;

  /// The cloud's last linked answer in this run: what the direct door is checked against while the cloud is silent.
  AdminStatus? _lastLinked;

  /// Counts sign-outs: a status that started before one remembers nothing.
  int _forgets = 0;

  /// Numbers the status calls; [_refused] is the newest one that was refused.
  int _asked = 0;
  int _refused = 0;

  /// An answer that came after the wait: it may only take the link away, never give one.
  Future<void> _late(Result<AdminStatus?> r, int asked) async {
    final ends = switch (r) {
      Err(:final failure) => !_silent(failure),
      Ok(:final value) => value == null || value.phase != AdminLinkPhase.linked,
    };
    if (!ends) return;
    if (asked > _refused) _refused = asked;
    _lastLinked = null;
    await _tunnel.reset();
  }

  AdminPanelsRepository get _active => _tunnel.repo ?? _cloud;

  /// Orders a send and a forget against each other. The key record itself is guarded by the key store's own queue (inside each repository), so saveLastDownSeq does not use this one.
  final _queue = AdminQueue();

  @override
  AdminDirectMiss? get directMiss => switch (_tunnel) {
    final AdminMissRail t => t.directMiss,
    _ => null,
  };

  @override
  void endRest() {
    if (_tunnel case final AdminRestable t) t.endRest();
  }

  @override
  Future<Result<AdminStatus?>> status() async {
    final forgets = _forgets;
    final asked = ++_asked;
    final known = _lastLinked;
    final call = _cloud.status();
    final r = known == null
        ? await call
        : await call.timeout(
            adminCloudStatusWait,
            onTimeout: () {
              unawaited(call.then((late) => _late(late, asked)));
              return Err(readableFailure(TimeoutException('cloud status')));
            },
          );
    if (r is Ok<AdminStatus?> && r.value != null) {
      final s = r.value!;
      // Asked before a refusal that has come since: it gives nothing.
      if (asked < _refused) {
        return Err(readableFailure(TimeoutException('cloud status')));
      }
      if (s.phase != AdminLinkPhase.linked) _refused = asked;
      _lastLinked = forgets == _forgets && s.phase == AdminLinkPhase.linked
          ? s
          : null;
      await _tunnel.choose(
        s,
        rereadEndpoint: () => _cloud.refreshEndpoint(force: true),
      );
      return _built(s);
    }
    // A silent cloud leaves the wait after a stalled fetch as it is.
    if (r case Err(:final failure) when _silent(failure)) {
      final last = _lastLinked;
      if (last == null) {
        await _tunnel.drop();
        return r;
      }
      // The cloud is silent: the direct door, with the same proof as ever.
      await _tunnel.choose(last, rereadEndpoint: () async {});
      // Refused or signed out while the door was checked.
      if (!identical(_lastLinked, last)) {
        await _tunnel.drop();
        return r;
      }
      return _tunnel.repo == null ? r : _built(last);
    }
    // A refusal ends the direct road at once and the remembered link with it. "Denied" and "not the owner" (null) end the link itself.
    if (asked > _refused) _refused = asked;
    _lastLinked = null;
    if (r case Err(:final failure) when failure is! DeniedFailure) {
      await _tunnel.drop();
    } else {
      await _tunnel.reset();
    }
    return r;
  }

  Future<Result<AdminStatus?>> _built(AdminStatus s) async {
    // Read before the next await: the rail and the road of this pass must agree.
    final direct = _tunnel.repo;
    final computerAgeSec = direct == null
        ? null
        : switch (_tunnel) {
            final AdminAgeRail t => t.computerAgeSec,
            _ => null,
          };
    final target = direct ?? _cloud;
    final rail = _tunnel.rail;
    return Ok(
      AdminStatus(
        s.phase,
        code: s.code,
        epoch: s.epoch,
        computerAgeSec: computerAgeSec,
        rail: rail,
        railChanged: await _tunnel.savedRailDiffers(rail),
        road: AdminRoad.of(
          target,
          send: (m) => _queue.run(() => target.send(m)),
        ),
      ),
    );
  }

  @override
  Future<Result<AdminStatus>> startLink() {
    _lastLinked = null;
    return _cloud.startLink();
  }

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) {
    _lastLinked = null;
    return _cloud.confirmLink(shownCode);
  }

  @override
  Future<Result<List<AdminRow>>> fetch(int afterId) => _active.fetch(afterId);

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) =>
      _queue.run(() => _active.send(message));

  @override
  Future<Result<AdminSentRef?>> sendByCloud(Map<String, Object?> message) =>
      _queue.run(() => _cloud.send(message));

  @override
  Future<int> lastDownSeq(int epoch) => _active.lastDownSeq(epoch);

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) =>
      _active.saveLastDownSeq(epoch, seq);

  @override
  Future<void> forget() {
    // Before the queue: a hanging send must not keep the old link alive.
    _lastLinked = null;
    _forgets++;
    return _queue.run(() async {
      // Key first: a choice made after this reset finds no key, one still probing sees the reset.
      try {
        await _cloud.forget();
      } finally {
        await _tunnel.reset();
      }
    });
  }
}

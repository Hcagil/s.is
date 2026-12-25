import 'dart:async';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../domain/admin_panels_repository.dart';
import '../domain/admin_answer.dart';
import 'admin_queue.dart';
import 'admin_tunnel.dart';

/// A cloud status with no answer for this long counts as failed; the call itself runs on.
const adminCloudStatusWait = Duration(seconds: 10);

/// Switches between tunnel (direct) and cloud repositories.
/// Tunnel is chosen once per [status] call; cloud is the fallback.
/// No cross-rail retry is performed for fetch or send.
final class SwitchingAdminPanelsRepository
    implements AdminPanelsRepository, AdminRestable {
  SwitchingAdminPanelsRepository(this._cloud, this._tunnel);

  final AdminCloudRepository _cloud;
  final AdminDirectRail _tunnel;

  /// The cloud's last linked answer in this run: what the direct door is checked against while the cloud is silent.
  AdminStatus? _lastLinked;

  AdminPanelsRepository get _active => _tunnel.repo ?? _cloud;

  /// Orders a send and a forget against each other. The key record itself is guarded by the key store's own queue (inside each repository), so saveLastDownSeq does not use this one.
  final _queue = AdminQueue();

  @override
  void endRest() {
    if (_tunnel case final AdminRestable t) t.endRest();
  }

  @override
  Future<Result<AdminStatus?>> status() async {
    final known = _lastLinked;
    final r = known == null
        ? await _cloud.status()
        : await _cloud.status().timeout(
            adminCloudStatusWait,
            onTimeout: () =>
                Err(readableFailure(TimeoutException('cloud status'))),
          );
    if (r is Ok<AdminStatus?> && r.value != null) {
      final s = r.value!;
      _lastLinked = s.phase == AdminLinkPhase.linked ? s : null;
      await _tunnel.choose(
        s,
        rereadEndpoint: () => _cloud.refreshEndpoint(force: true),
      );
      return _built(s);
    }
    // A passing server error leaves the direct road but keeps the wait after a stalled fetch. "Denied" and "not the owner" (null) end the link.
    if (r case Err(:final failure) when failure is! DeniedFailure) {
      final last = _lastLinked;
      if (last == null) {
        await _tunnel.drop();
        return r;
      }
      // The cloud is silent: the direct door, with the same proof as ever.
      await _tunnel.choose(last, rereadEndpoint: () async {});
      return _tunnel.repo == null ? r : _built(last);
    }
    _lastLinked = null;
    await _tunnel.reset();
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
  Future<int> lastDownSeq(int epoch) => _active.lastDownSeq(epoch);

  @override
  Future<void> saveLastDownSeq(int epoch, int seq) =>
      _active.saveLastDownSeq(epoch, seq);

  @override
  Future<void> forget() => _queue.run(() async {
    _lastLinked = null;
    // Key first: a choice made after this reset finds no key, one still probing sees the reset.
    try {
      await _cloud.forget();
    } finally {
      await _tunnel.reset();
    }
  });
}

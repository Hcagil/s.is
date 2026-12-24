import '../../../core/failure.dart';
import '../domain/admin_panels_repository.dart';
import '../domain/admin_answer.dart';
import 'admin_queue.dart';
import 'admin_tunnel.dart';

/// Switches between tunnel (direct) and cloud repositories.
/// Tunnel is chosen once per [status] call; cloud is the fallback.
/// No cross-rail retry is performed for fetch or send.
final class SwitchingAdminPanelsRepository implements AdminPanelsRepository {
  SwitchingAdminPanelsRepository(this._cloud, this._tunnel);

  final AdminCloudRepository _cloud;
  final AdminDirectRail _tunnel;

  AdminPanelsRepository get _active => _tunnel.repo ?? _cloud;

  /// Orders a send and a forget against each other. The key record itself is guarded by the key store's own queue (inside each repository), so saveLastDownSeq does not use this one.
  final _queue = AdminQueue();

  @override
  Future<Result<AdminStatus?>> status() async {
    final r = await _cloud.status();
    if (r is Ok<AdminStatus?> && r.value != null) {
      final s = r.value!;
      await _tunnel.choose(
        s,
        rereadEndpoint: () => _cloud.refreshEndpoint(force: true),
      );
      // Read before the next await: the rail and the road of this pass must agree.
      final direct = _tunnel.repo;
      final target = direct ?? _cloud;
      final rail = _tunnel.rail;
      return Ok(
        AdminStatus(
          s.phase,
          code: s.code,
          epoch: s.epoch,
          computerAgeSec: s.computerAgeSec,
          rail: rail,
          railChanged: await _tunnel.savedRailDiffers(rail),
          road: AdminRoad.of(
            target,
            send: (m) => _queue.run(() => target.send(m)),
          ),
        ),
      );
    }
    // A passing server error leaves the direct road but keeps the wait after a stalled fetch. "Denied" and "not the owner" (null) end the link.
    if (r case Err(:final failure) when failure is! DeniedFailure) {
      await _tunnel.drop();
    } else {
      await _tunnel.reset();
    }
    return r;
  }

  @override
  Future<Result<AdminStatus>> startLink() => _cloud.startLink();

  @override
  Future<Result<AdminStatus>> confirmLink(String shownCode) =>
      _cloud.confirmLink(shownCode);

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
    // Key first: a choice made after this reset finds no key, one still probing sees the reset.
    try {
      await _cloud.forget();
    } finally {
      await _tunnel.reset();
    }
  });
}

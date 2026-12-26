import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';

import 'last_session_fakes.dart';
import 'offline_net.dart';

/// The session check and member read go over the same network as everything else.
class OfflineAuth extends ColdAuth {
  final Net net;

  OfflineAuth(this.net);

  @override
  Future<Result<bool>> activateSession() async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return const Ok(true);
  }

  @override
  Future<Result<Member>> currentMember() async {
    final f = await net.gate();
    if (f != null) return Err(f);
    return Ok(member);
  }
}

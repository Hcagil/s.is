import '../../../core/failure.dart';
import '../domain/admin_push.dart';
import 'admin_tunnel.dart';
import 'supabase_admin_push.dart';

/// [AdminPush] on the direct rail when it is chosen, else (or when that join fails) on the cloud.
final class SwitchingAdminPush implements AdminPush {
  SwitchingAdminPush(this._cloud, this._tunnel);
  final AdminPush _cloud;
  final AdminDirectRail _tunnel;

  @override
  Future<Result<Stream<void>>> listen() async {
    final c = _tunnel.client;
    if (c != null) {
      final r = await SupabaseAdminPush(c).listen();
      if (r is Ok<Stream<void>>) return r;
    }
    return _cloud.listen();
  }
}

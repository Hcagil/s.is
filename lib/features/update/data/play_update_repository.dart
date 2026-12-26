import 'package:flutter/services.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/failure.dart';
import '../../../data/failures.dart';
import '../domain/update_repository.dart';
import 'app_config_update_policy.dart';

/// [UpdateRepository] backed by `app_config` and Google Play in-app updates.
final class PlayUpdateRepository
    with AppConfigUpdatePolicy
    implements UpdateRepository {
  PlayUpdateRepository(this.client);

  @override
  final SupabaseClient client;

  @override
  Future<Result<PlayUpdateCheck>> checkForUpdate() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.installStatus == InstallStatus.downloaded) {
        return Ok(const PlayUpdateCheck(downloaded: true));
      }
      final offered =
          info.updateAvailability == UpdateAvailability.updateAvailable &&
          info.flexibleUpdateAllowed;
      return Ok(
        PlayUpdateCheck(
          offeredBuild: offered ? info.availableVersionCode : null,
          updatePriority: info.updatePriority,
        ),
      );
    } catch (e) {
      // Not installed from Play, or an unsupported platform: no update.
      return Err(readableFailure(e));
    }
  }

  @override
  Future<void> startFlexibleUpdate() async =>
      _requireSuccess(await InAppUpdate.startFlexibleUpdate());

  @override
  Future<void> completeFlexibleUpdate() => InAppUpdate.completeFlexibleUpdate();

  // Play is asked on every tap: one answer serves one update window. The limit
  // is on the question only; an open update window may take as long as it takes.
  @override
  Future<void> startImmediateUpdate() async {
    final info = await InAppUpdate.checkForUpdate().timeout(
      const Duration(milliseconds: 700),
    );
    if (info.updateAvailability == UpdateAvailability.updateNotAvailable ||
        !info.immediateUpdateAllowed) {
      throw StateError('no immediate update');
    }
    _requireSuccess(await InAppUpdate.performImmediateUpdate());
  }

  /// Play answers a refusal or a failure with a value, not a throw.
  static void _requireSuccess(AppUpdateResult result) {
    if (result != AppUpdateResult.success) {
      throw StateError('update ${result.name}');
    }
  }

  // Play is named natively so no other app can be offered.
  @override
  Future<bool> openStoreListing() async {
    const channel = MethodChannel('sis/store');
    try {
      return await channel.invokeMethod<bool>('openPlayListing') ?? false;
    } catch (_) {
      return false;
    }
  }
}

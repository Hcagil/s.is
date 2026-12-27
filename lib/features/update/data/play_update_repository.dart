import 'package:flutter/services.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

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

  // A timeout cannot cancel the native start, so Play is told until when it may
  // still open. shortcut: a start begun in time but answering after _answerBy
  // still gets the web page too; closing that means the web fallback in native.
  static const _startBy = Duration(milliseconds: 500);
  static const _answerBy = Duration(milliseconds: 900);

  // Play is named natively so no other app can take a market:// link; without Play, the web page.
  @override
  Future<bool> openStoreListing() async {
    const channel = MethodChannel('sis/store');
    try {
      final opened = await channel
          .invokeMethod<bool>('openPlayListing', {
            'before': DateTime.now().add(_startBy).millisecondsSinceEpoch,
          })
          .timeout(_answerBy);
      if (opened ?? false) return true;
    } catch (_) {
      // Play could not be opened; fall through to the web listing.
    }
    try {
      return await launchUrl(
        Uri.parse('https://play.google.com/store/apps/details?id=com.esd.sis'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}

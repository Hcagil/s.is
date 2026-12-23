import 'dart:async';
import 'dart:developer';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/sign_out_wipe.dart';
import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import 'admin_drafts.dart';
import 'admin_files_controller.dart';
import 'admin_panels_controller.dart';

/// Wipes what the admin panels keep on this phone when the session ends, like attachmentCacheOwnerProvider.
final adminOwnerWipeProvider = Provider<void>((ref) {
  ref.listen(sessionControllerProvider, (_, next) {
    switch (next.value) {
      case SignedOut() || Denied() || Replaced():
        unawaited(_wipe(ref));
      case _:
    }
  }, fireImmediately: true);
});

/// The same wipe for the server's clear "not the owner" at the start (adminEntryProvider).
final adminWipeProvider = Provider<Future<void> Function()>(
  (ref) =>
      () => _wipe(ref),
);

Future<void> _wipe(Ref ref) async {
  try {
    await wipeSignOutKeys([
      () async => countAdminWipe(ref.read(adminFileTransferProvider)),
      () async {
        if (ref.exists(adminPanelsProvider)) {
          ref.read(adminPanelsProvider.notifier)
            ..beginWipe()
            ..lock();
        }
      },
      () => ref.read(adminPanelsRepositoryProvider).forget(),
      () => ref.read(adminSnapshotStoreProvider).clear(),
      () => ref.read(adminSeenStoreProvider).clear(),
      () => ref.read(adminDraftsProvider).wipe(),
      () => ref.read(adminFilesProvider.notifier).wipe(),
    ]);
  } catch (e) {
    // Fixed words and the error type only, never the message (it could carry a key or id).
    log('admin wipe failed: ${e.runtimeType}', name: 'sis.adminWipe');
  }
}

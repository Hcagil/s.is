import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/session_controller.dart';
import '../../auth/domain/session_state.dart';
import '../../chat/application/chat_controllers.dart';
import '../domain/backup.dart';
import '../domain/backup_server.dart';
import 'backup_uploader.dart';

/// What the backup needs from the platform; null (tests) = nothing is saved. main.dart overrides it.
final backupSetupProvider =
    Provider<
      ({
        BackupRemote remote,
        BackupSource source,
        BackupKeyStore keys,
        BackupCipher cipher,
      })?
    >((_) => null);

/// The upload of the signed-in person's copies; one per account. Watched once from the app shell.
final backupUploaderProvider = Provider<BackupUploader?>((ref) {
  final me = ref.watch(currentUserIdProvider);
  final setup = ref.watch(backupSetupProvider);
  if (me == null || setup == null) return null;

  // Only the confirmed signed-in person: the key is read for nobody else.
  String? person() {
    final s = ref.read(sessionControllerProvider).value;
    return s is Allowed && s.confirmed && s.member.userId == me ? me : null;
  }

  final uploader = BackupUploader(
    remote: setup.remote,
    source: setup.source,
    keys: setup.keys,
    cipher: setup.cipher,
    person: person,
  );
  ref.listen(sessionControllerProvider, (prev, next) {
    final v = next.value;
    final before = prev?.value;
    if (v is Allowed &&
        v.confirmed &&
        !(before is Allowed && before.confirmed)) {
      uploader.poke(fresh: true);
    }
  });
  final rejoin = ref
      .watch(realtimeRejoinedProvider)
      .listen((_) => uploader.poke(fresh: true));
  ref.onDispose(() {
    unawaited(rejoin.cancel());
    unawaited(uploader.dispose());
  });
  uploader.listen();
  return uploader;
});

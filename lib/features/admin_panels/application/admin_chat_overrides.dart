import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../core/failure.dart';
import '../../autodownload/application/auto_download_controller.dart';
import '../../autodownload/domain/auto_download_settings.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/domain/message.dart';
import '../domain/admin_file_entry.dart';
import 'admin_files_controller.dart';

/// Provider overrides that make the normal chat's file widgets (FileCard,
/// VideoCard) read the Admin Talk file store instead of the chat repository.
/// Put them in a ProviderScope around the Talk conversation view.
List<Override> adminChatOverrides() => [
  storedFileProvider.overrideWith((ref, key) {
    final entry = ref
        .watch(adminFilesProvider)
        .where((e) => e.id == key.id)
        .firstOrNull;
    // 'thumb.jpg' is reserved for the video poster: never a file here.
    if (entry == null || key.name == 'thumb.jpg' || key.name != entry.name) {
      return null;
    }
    return entry.localPath ?? entry.srcPath;
  }),
  fileDownloadsProvider.overrideWith(AdminFileDownloads.new),
  // Nothing in Talk may reach the chat's storage or its cache: the video card's
  // poster read fails at once (dark placeholder); admin has no local poster.
  attachmentBytesProvider.overrideWith((ref, path) => _noNetwork()),
  // The chat's photo card, fed by the admin files: a card on screen is the only thing that loads a photo.
  attachmentThumbProvider.overrideWith(_photoBytes),
  photoGateProvider.overrideWith(_photoGate),
  avatarBytesProvider.overrideWith((ref, path) => _noNetwork()),
];

Future<Uint8List> _photoBytes(Ref ref, String id) async {
  final (photo, path) = ref.watch(
    adminFilesProvider.select((l) {
      final e = l.where((x) => x.id == id).firstOrNull;
      return (e?.isReceivedPhoto ?? false, e?.localPath);
    }),
  );
  // A video poster: there is none in Talk.
  if (!photo) return _noNetwork();
  if (path != null) return File(path).readAsBytes();
  await Future<void>.value();
  if (!ref.mounted) return Completer<Uint8List>().future;
  unawaited(ref.read(adminFilesProvider.notifier).localPathFor(id));
  return Completer<Uint8List>().future;
}

/// The chat's rule: on the phone already, asked by a tap, or the auto-download setting for photos.
Future<bool> _photoGate(Ref ref, String id) async {
  final (failed, path) = ref.watch(
    adminFilesProvider.select((l) {
      final e = l.where((x) => x.id == id).firstOrNull;
      return (e?.state == AdminFileState.failed, e?.localPath);
    }),
  );
  if (path != null) return true;
  if (failed) return false;
  if (ref.watch(photoApprovalsProvider).contains(id)) return true;
  try {
    return await ref.watch(autoDownloadNowProvider(MediaKind.photos).future);
  } catch (_) {
    // The network could not be told: load, as the chat does.
    return true;
  }
}

/// Photos whose bytes cannot be drawn: they show as a file.
final adminBrokenPhotosProvider =
    NotifierProvider<AdminBrokenPhotos, Set<String>>(AdminBrokenPhotos.new);

class AdminBrokenPhotos extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};
  void add(String id) {
    if (!state.contains(id)) state = {...state, id};
  }
}

Future<Uint8List> _noNetwork() =>
    Future.error(const NotAllowedFailure(reason: 'admin-talk-sealed'));

/// The chat's download tracker, fed by the admin file entries.
class AdminFileDownloads extends FileDownloads {
  @override
  Map<String, double> build() => {
    for (final e in ref.watch(adminFilesProvider))
      if (e.state == AdminFileState.receiving) e.id: e.progress ?? 0.0,
  };

  // The admin file controller already downloads by itself.
  @override
  Future<Failure?> start(Message message) async => null;

  @override
  void auto(Message message) {}
}

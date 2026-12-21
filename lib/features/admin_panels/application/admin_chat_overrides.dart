import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../core/failure.dart';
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
  attachmentThumbProvider.overrideWith((ref, path) => _noNetwork()),
  avatarBytesProvider.overrideWith((ref, path) => _noNetwork()),
];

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

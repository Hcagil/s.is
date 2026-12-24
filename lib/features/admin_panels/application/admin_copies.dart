import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../chat/application/chat_controllers.dart';
import '../../chat/domain/file_repository.dart';
import '../../chat/domain/video.dart';
import '../../chat/domain/video_gallery.dart';

/// Admin Panels keep their copies in a folder only they write to; main wires
/// these three to it. Unwired (tests) they are the chat's own.
final adminDeviceFilesProvider = Provider<DeviceFiles>(
  (ref) => ref.watch(deviceFilesProvider),
);

final adminDeviceVideosProvider = Provider<DeviceVideos>(
  (ref) => ref.watch(deviceVideosProvider),
);

final adminVideoGalleryProvider = Provider<VideoGallery>(
  (ref) => ref.watch(videoGalleryProvider),
);

/// Deletes that folder whole (owner wipe). Does nothing until wired: the
/// fallback above is the chat's folder, which must not be deleted.
final adminCopiesClearProvider = Provider<Future<void> Function()>(
  (_) => () async {},
);

/// Empties the camera's cache folder (owner wipe). Does nothing until wired.
final adminCaptureClearProvider = Provider<Future<void> Function()>(
  (_) => () async {},
);

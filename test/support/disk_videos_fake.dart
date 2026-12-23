// test/support/disk_videos_fake.dart
import 'dart:io';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/video.dart';

import 'video_fakes.dart';

/// [DeviceVideosFake] over real files, so a test can see which copy is left on the phone.
class DiskVideosFake extends DeviceVideosFake {
  DiskVideosFake(this.root);
  final String root;

  VideoSource source(String id) {
    final folder = Directory('$root/videos/$id');
    folder.createSync(recursive: true);
    final movPath = '${folder.path}/Beach day.mov';
    final thumbPath = '${folder.path}/thumb.jpg';
    File(movPath).writeAsStringSync('mov');
    File(thumbPath).writeAsStringSync('jpg');
    return VideoSource(
      id: id,
      path: movPath,
      name: 'Beach day.mov',
      size: 31457280,
      durationMs: 41000,
      width: 1920,
      height: 1080,
      thumbPath: thumbPath,
    );
  }

  bool hasSource(String id) =>
      File('$root/videos/$id/Beach day.mov').existsSync();

  bool hasThumb(String id) => File('$root/videos/$id/thumb.jpg').existsSync();

  @override
  void compressOk(int i, {int size = 8388608}) {
    final s = compressions[i].source;
    final out = '$root/videos/${s.id}/small.mp4';
    // A late result still lands on the phone after its folder was removed.
    File(out)
      ..createSync(recursive: true)
      ..writeAsStringSync('mp4');
    // Like the real one: a late success for a row that already failed keeps the source.
    final keep = s.keepSource?.call() ?? false;
    if (!keep && File(s.path).existsSync()) File(s.path).deleteSync();
    compressions[i].answer.complete(
      Ok(
        PickedFile(
          id: s.id,
          path: out,
          name: videoFileName(s.name),
          mime: videoMime,
          size: size,
          durationMs: s.durationMs,
          thumbPath: s.thumbPath,
        ),
      ),
    );
  }

  @override
  Future<void> discard(VideoSource source) async {
    await super.discard(source);
    final d = File(source.path).parent;
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
}

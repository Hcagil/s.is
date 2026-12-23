// test/features/admin_panels/presentation/admin_wipe_own_folders_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/data/flutter_device_videos.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/disk_videos_fake.dart';
import '../../../support/file_fakes.dart' show DeviceFilesFake;
import '../../../support/talk_picker_host.dart';
import 'admin_talk_picker_video_test.dart' show sendVideos;

/// Videos as in the tests, but thrown away by the real code of the app.
class RealDiscard extends DiskVideosFake {
  RealDiscard(Directory docs)
    : real = FlutterDeviceVideos(DeviceFilesFake(), root: () async => docs),
      super('${docs.path}/files');
  final FlutterDeviceVideos real;
  @override
  Future<void> discard(VideoSource source) {
    discarded.add(source.id);
    return real.discard(source);
  }
}

VideoSource moved(VideoSource s, String dir) => VideoSource(
  id: s.id,
  path: '$dir/${s.name}',
  name: s.name,
  size: s.size,
  durationMs: s.durationMs,
  width: s.width,
  height: s.height,
  thumbPath: '$dir/thumb.jpg',
);

void main() {
  for (final linked in [false, true]) {
    testWidgets(
      'the wipe deletes the own folder, never one ${linked ? 'behind a link' : 'elsewhere on the phone'}',
      (t) async {
        final tmp = Directory.systemTemp.createTempSync('wipe_own');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });
        final docs = Directory('${tmp.path}/docs');
        final files = Directory('${docs.path}/files')
          ..createSync(recursive: true);
        final v = RealDiscard(docs);
        final own = v.source('own');
        var other = DiskVideosFake('${tmp.path}/other').source('other');
        final foreign = File(other.path).parent.path;
        final keep = File('$foreign/keep.txt')..writeAsStringSync('keep');
        if (linked) {
          final way = '${files.path}/videos/way';
          Link(way).createSync(foreign);
          other = moved(other, way);
        }
        v.pickResult = VideoPick(videos: [own, other]);
        final h = TalkPickerHost(root: files, videos: v);
        await h.open(t);
        await sendVideos(t, h);
        v.compressFail(0, const VideoFailedFailure());
        await h.go(t);
        v.compressFail(1, const VideoFailedFailure());
        await h.go(t);
        expect(h.entries, hasLength(2), reason: 'setup: both are in the list');
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
        h.container.dispose();
        final again = TalkPickerHost(
          root: files,
          store: h.store,
          videos: RealDiscard(docs),
          realEntry: true,
          listening: false,
        );
        again.repo.statusResult = const Ok<AdminStatus?>(null);
        await again.home(t);
        await again.go(t, 60);
        expect(again.repo.statusCalls, greaterThan(0), reason: 'setup');
        expect(
          again.videos.discarded,
          hasLength(2),
          reason: 'setup: the app wanted to delete both',
        );
        expect(v.hasSource('own'), isFalse, reason: 'the own copy is gone');
        expect(Directory('${files.path}/videos/own').existsSync(), isFalse);
        expect(
          keep.existsSync(),
          isTrue,
          reason: 'nothing outside the app is deleted',
        );
        await again.close(t);
      },
    );
  }
}

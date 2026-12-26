// A photo or video still on its way when the owner wipe runs is dropped: not sent, no row, no copy.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_copies.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/disk_videos_fake.dart';
import '../../../support/fakes.dart' show photoPng;
import '../../../support/talk_picker_host.dart';
import '../../../support/video_gallery_fakes.dart';
import 'admin_talk_picker_video_test.dart' show sendVideos;
import 'admin_talk_picture_card_test.dart' show sendPhoto;

final photo = PickedImage(
  bytes: photoPng,
  contentType: 'image/png',
  extension: 'png',
  preview: photoPng,
);

class Scene {
  Scene({required bool grid}) {
    h = TalkPickerHost(
      root: p.files,
      // Like the real one, the video service of the chat deletes by path.
      videos: DiskVideosFake(p.files.path),
      videoGallery: grid ? VideoGalleryFake(videos: galleryVideos(3)) : null,
      extra: [...p.extra, adminVideoGalleryProvider.overrideWithValue(own)],
    );
  }
  final p = OwnFolderPhone();
  final own = VideoGalleryFake(videos: galleryVideos(3));
  late final TalkPickerHost h;
}

/// Brings one photo or video on its way and returns what lets it arrive.
typedef OnItsWay = Future<void Function()> Function(WidgetTester t, Scene s);

final ways = <String, OnItsWay>{
  'camera': (t, s) async {
    s.h.picker.shot = photo;
    await s.h.clip(t, 'attach-photo');
    s.h.picker.hold();
    await s.h.tap(t, 'sheet-camera');
    expect(s.h.picker.cameraCalls, 1, reason: 'setup');
    return s.h.picker.release;
  },
  "the phone's Gallery": (t, s) async {
    s.h.picker.offered = [photo];
    await s.h.clip(t, 'attach-photo');
    s.h.picker.hold();
    await s.h.tap(t, 'sheet-from-app');
    expect(s.h.picker.attachmentCalls, 1, reason: 'setup');
    return s.h.picker.release;
  },
  'our picker, Send pressed': (t, s) async {
    s.h.gallery.holdLoad();
    await sendPhoto(t, s.h);
    expect(s.h.gallery.loadedIds, isNotEmpty, reason: 'setup');
    return s.h.gallery.releaseLoad;
  },
  'the big photo view, still opening': (t, s) async {
    await s.h.clip(t, 'attach-photo');
    s.h.gallery.holdLoad();
    await s.h.tap(t, 'sheet-photo-p0');
    return s.h.gallery.releaseLoad;
  },
  'crop, Done pressed': (t, s) async {
    s.h.renderer.answer = photo;
    s.h.renderer.gate = Completer<void>();
    await s.h.clip(t, 'attach-photo');
    await s.h.tap(t, 'sheet-photo-p0');
    await s.h.tap(t, 'preview-crop');
    await s.h.tap(t, 'crop-free-done');
    expect(s.h.renderer.cuts, hasLength(1), reason: 'setup');
    return s.h.renderer.gate!.complete;
  },
  "the phone's video screen": (t, s) async {
    s.p.videos.heldPick = Completer<VideoPick>();
    await s.h.clip(t, 'attach-video');
    return () => s.p.videos.heldPick!.complete(
      VideoPick(videos: [s.p.videos.source('a')]),
    );
  },
  'video grid, Send pressed': (t, s) async {
    await s.h.clip(t, 'attach-video');
    await s.h.tap(t, 'video-grid-v0');
    await s.h.tap(t, 'video-send');
    expect(s.own.prepares, hasLength(1), reason: 'setup');
    return () => s.own.prepares.single.answer.complete(
      VideoPick(videos: [s.p.videos.source('a')]),
    );
  },
  'video being shrunk': (t, s) async {
    s.p.videos.pickResult = VideoPick(videos: [s.p.videos.source('a')]);
    await sendVideos(t, s.h);
    expect(s.p.videos.compressions, hasLength(1), reason: 'setup');
    return () => s.p.videos.compressOk(0);
  },
};

void main() {
  for (final MapEntry(key: name, value: way) in ways.entries) {
    for (final how in ['not the owner any more', 'unlinked', 'signed out']) {
      testWidgets('$name, then $how: nothing is sent and nothing stays', (
        WidgetTester t,
      ) async {
        final s = Scene(grid: name.startsWith('video grid'));
        final h = s.h;
        await h.open(t);
        final arrive = await way(t, s);
        expect(h.fileMessages, isEmpty, reason: 'setup: still on its way');
        if (how == 'signed out') {
          h.emit(const SignedOut());
        } else {
          h.repo.statusResult = how == 'unlinked'
              ? const Ok<AdminStatus?>(
                  AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
                )
              : const Ok<AdminStatus?>(null);
          unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
        }
        await h.go(t, 40);
        expect(h.unlocked, isFalse, reason: 'setup: wiped');
        arrive();
        await h.go(t, 60);
        expect(h.transfer.asks, isEmpty, reason: 'nothing is uploaded');
        expect(h.fileMessages, isEmpty);
        expect(h.entries, isEmpty, reason: 'no row');
        expect(s.p.copies, isEmpty, reason: 'no copy');
        expect(s.p.chatFile.existsSync(), isTrue);
        expect(t.takeException(), isNull);
        await h.close(t);
      });
    }
  }
}

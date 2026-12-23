// test/features/admin_panels/presentation/admin_lock_pages_again_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/disk_videos_fake.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/video_gallery_fakes.dart';
import '../application/admin_fakes.dart';

const longAway = Duration(minutes: 2, seconds: 5);
Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets(
    'a real lock while the grid copies the chosen videos: no copy is left',
    (WidgetTester t) async {
      final root = Directory.systemTemp.createTempSync('talk_lock_video');
      final v = DiskVideosFake(root.path);
      final g = VideoGalleryFake(videos: galleryVideos(3));
      final h = TalkPickerHost(root: root, videos: v, videoGallery: g);
      await h.open(t);
      await h.clip(t, 'attach-video');
      await h.tap(t, 'video-grid-v0');
      await h.tap(t, 'video-send');
      expect(g.prepares, hasLength(1), reason: 'setup: copying');
      h.unlock.result = AdminUnlockResult.cancelled;
      await h.away(t, longAway);
      expect(h.unlocked, isFalse, reason: 'setup: locked');
      final copied = v.source('a');
      expect(
        v.hasSource('a') && v.hasThumb('a'),
        isTrue,
        reason: 'setup: the copy is there',
      );
      g.prepares.single.answer.complete(VideoPick(videos: [copied]));
      await h.go(t);
      await h.back(t);
      await h.go(t, 40);
      expect(v.hasSource('a'), isFalse);
      expect(v.hasThumb('a'), isFalse);
      expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
      expect(v.compressions, isEmpty);
      expect(h.fileMessages, isEmpty);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  for (final (name, tile, page) in [
    ('photo grid', 'attach-photo', 'sheet-photo-p0'),
    ('caption page', 'attach-photo', 'preview-caption'),
    ('video grid', 'attach-video', 'video-grid-v0'),
  ]) {
    testWidgets(
      'after a real lock the wait for the $name ends: the next pause locks at once and the paperclip works again',
      (WidgetTester t) async {
        final h = TalkPickerHost(
          videoGallery: VideoGalleryFake(videos: galleryVideos(3)),
        );
        await h.open(t);
        await h.clip(t, tile);
        if (page == 'preview-caption') await h.tap(t, 'sheet-photo-p0');
        expect(k(page), findsOneWidget, reason: 'setup');
        h.repo.fetchQueue = [
          [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
        ];
        await h.away(t, longAway);
        expect(h.unlocked, isFalse, reason: 'setup: locked');
        await h.back(t);
        await h.go(t, 40);
        expect(h.unlocked, isTrue, reason: 'setup: unlocked again');
        expect(k(page), findsNothing);
        if (k('admin-talk-back').evaluate().isEmpty) {
          if (k('admin-conv-tile-c1').evaluate().isEmpty) {
            await t.tap(
              find.descendant(
                of: k('admin-bottom-bar'),
                matching: find.text('Talk'),
              ),
            );
            await h.go(t);
          }
          await t.tap(k('admin-conv-tile-c1'));
          await h.go(t);
        }
        await h.clip(t, tile);
        expect(
          k(tile == 'attach-photo' ? 'sheet-photo-p0' : 'video-grid-v0'),
          findsOneWidget,
          reason: 'the paperclip works again',
        );
        await t.binding.handlePopRoute();
        await h.go(t);
        h.unlock.result = AdminUnlockResult.cancelled;
        await h.away(t, Duration.zero);
        expect(h.unlocked, isFalse, reason: 'no picker is waited for any more');
        await h.back(t);
        await h.close(t);
      },
    );
  }
}

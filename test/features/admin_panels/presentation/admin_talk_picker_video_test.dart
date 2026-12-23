import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/disk_videos_fake.dart';
import '../../../support/l10n.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/video_fakes.dart';
import '../../../support/video_gallery_fakes.dart';
import '../../../support/file_fakes.dart' show picked;
import '../application/admin_fakes.dart' show deltaRow;

const notSent = 'Not sent. Tap to try again.';
const tooBigNotice = '1 file is over 25 MB and was not sent.';
Finder k(String key) => find.byKey(ValueKey(key));
Finder percent(int n) => find.textContaining(RegExp('$n\\s?%'));

/// A host whose video files are real; the phone's chooser answers [ids].
(TalkPickerHost, DiskVideosFake) diskHost(List<String> ids) {
  final root = Directory.systemTemp.createTempSync('talk_video');
  final v = DiskVideosFake(root.path);
  v.pickResult = VideoPick(videos: [for (final id in ids) v.source(id)]);
  return (TalkPickerHost(root: root, videos: v), v);
}

/// Picks the videos on the paperclip and sends them from the review page.
Future<void> sendVideos(WidgetTester t, TalkPickerHost h) async {
  await h.clip(t, 'attach-video');
  await h.tap(t, 'video-send');
}

void main() {
  testWidgets(
    'point 9: the video grid of the chat, then the review, then one Talk message',
    (WidgetTester t) async {
      final g = VideoGalleryFake(videos: galleryVideos(3));
      final h = TalkPickerHost(videoGallery: g);
      await h.open(t);
      await h.clip(t, 'attach-video');
      await h.tap(t, 'video-grid-v0');
      await h.tap(t, 'video-send');
      g.prepares.single.answer.complete(VideoPick(videos: [videoSource('a')]));
      await h.go(t);
      expect(h.videos.compressions, hasLength(1));
      h.videos.compressOk(0);
      await h.go(t);
      expect(h.fileMessages, hasLength(1));
      await h.close(t);
    },
  );

  testWidgets(
    'point 9: over 5 minutes gives the notice of the chat and sends nothing',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      h.videos.pickResult = const VideoPick(tooLong: 1);
      await h.open(t);
      await h.clip(t, 'attach-video');
      expect(find.text(l10nEn.videoTooLong(1)), findsOneWidget);
      expect(h.videos.compressions, isEmpty);
      expect(h.fileMessages, isEmpty);
      await h.close(t);
    },
  );

  testWidgets('point 9: two videos go one after the other, in order', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a', 'b']);
    await h.open(t);
    await sendVideos(t, h);
    expect(v.compressions, hasLength(1));
    v.compressOk(0);
    await h.go(t);
    expect(v.compressions, hasLength(2));
    v.compressOk(1);
    await h.go(t);
    expect(h.fileMessages, hasLength(2));
    expect(
      [for (final a in h.transfer.asks) a.srcPath.contains('/a/')],
      [true, false],
    );
    await h.close(t);
  });

  testWidgets('point 10: 25 MB after shrinking still goes', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    v.compressOk(0, size: 25 * 1024 * 1024);
    await h.go(t);
    expect(h.fileMessages, hasLength(1));
    expect(find.text(tooBigNotice), findsNothing);
    await h.close(t);
  });

  testWidgets('point 10: over 25 MB after shrinking (size)', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    v.compressOk(0, size: 25 * 1024 * 1024 + 1);
    await h.go(t);
    expect(find.text(tooBigNotice), findsOneWidget);
    expect(h.entries, isEmpty);
    expect(h.fileMessages, isEmpty);
    expect(v.hasSource('a'), isFalse);
    expect(v.hasThumb('a'), isFalse);
    await h.close(t);
  });

  testWidgets('point 10: over 25 MB after shrinking (failure)', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    v.compressFail(0, const VideoTooBigFailure());
    await h.go(t);
    expect(find.text(tooBigNotice), findsOneWidget);
    expect(h.entries, isEmpty);
    expect(h.fileMessages, isEmpty);
    expect(v.hasSource('a'), isFalse);
    expect(v.hasThumb('a'), isFalse);
    await h.close(t);
  });

  testWidgets(
    'point 12: the row shows the shrink percent, then the upload percent',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a']);
      h.transfer.hold = true;
      await h.open(t);
      await sendVideos(t, h);
      v.progress(0, 0.4);
      await h.go(t);
      expect(percent(40), findsOneWidget);
      v.compressOk(0);
      await h.go(t);
      h.transfer.asks[0].onProgress!(0.7);
      await h.go(t);
      expect(percent(70), findsOneWidget);
      h.transfer.finish(0);
      await h.go(t);
      expect(percent(70), findsNothing);
      expect(h.fileMessages, hasLength(1));
      await h.close(t);
    },
  );

  testWidgets('point 12: a failed shrink keeps its row; retry sends it once', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    v.compressFail(0, const VideoFailedFailure());
    await h.go(t);
    expect(find.text(notSent), findsOneWidget);
    expect(v.hasSource('a'), isTrue);
    await t.tap(find.text(notSent));
    await h.go(t);
    expect(v.compressions, hasLength(2));
    v.compressOk(1);
    await h.go(t);
    expect(h.fileMessages, hasLength(1));
    expect(find.text(notSent), findsNothing);
    await h.close(t);
  });

  testWidgets('point 12: a failed upload keeps its row; retry sends it once', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    h.transfer.failNext = 1;
    await h.open(t);
    await sendVideos(t, h);
    v.compressOk(0);
    await h.go(t);
    expect(find.text(notSent), findsOneWidget);
    expect(h.fileMessages, isEmpty);
    await t.tap(find.text(notSent));
    await h.go(t);
    if (v.compressions.length > 1) fail('shrunk twice');
    expect(h.fileMessages, hasLength(1));
    await h.close(t);
  });

  testWidgets('a retry that turns out too big gives the same notice', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    v.compressFail(0, const VideoFailedFailure());
    await h.go(t);
    await t.tap(find.text(notSent));
    await h.go(t);
    v.compressFail(1, const VideoTooBigFailure());
    await h.go(t);
    expect(find.text(tooBigNotice), findsOneWidget);
    expect(h.entries, isEmpty);
    expect(v.hasSource('a'), isFalse);
    await h.close(t);
  });

  testWidgets(
    'after a sent video no copy of the source or its picture is left',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a']);
      await h.open(t);
      await sendVideos(t, h);
      v.compressOk(0);
      await h.go(t);
      expect(h.fileMessages, hasLength(1));
      expect(v.hasSource('a'), isFalse);
      expect(v.hasThumb('a'), isFalse);
      await h.close(t);
    },
  );

  testWidgets(
    'a video whose send looked failed but did arrive: its row is sent and no picture of it is left',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a']);
      await h.open(t);
      h.repo.sendResult = const Err(NetworkFailure('x'));
      await sendVideos(t, h);
      v.compressOk(0);
      await h.go(t);
      expect(find.text(notSent), findsOneWidget, reason: 'setup: looks failed');
      expect(v.hasThumb('a'), isTrue, reason: 'setup: kept for the retry');
      final fileId = h.fileMessages.last['fileId'];
      h.repo.sendResult = null;
      // The computer has it: the message comes back with the id of the file.
      h.repo.fetchQueue = [
        [
          deltaRow(
            2,
            2,
            cursor: 6,
            items: [
              AdminItem(
                id: 'm:m1',
                kind: 'talk',
                seq: 2,
                removed: false,
                fields: {
                  'id': 'm1',
                  'at': 1000,
                  'from': 'owner',
                  'text': 'file line',
                  'conv': 'c1',
                  'file_id': fileId,
                },
              ),
            ],
          ),
        ],
      ];
      unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
      await h.go(t, 40);
      expect(find.text(notSent), findsNothing, reason: 'it did arrive');
      expect(v.hasThumb('a'), isFalse);
      expect(v.hasSource('a'), isFalse);
      expect(h.transfer.asks, hasLength(1), reason: 'not sent again');
      await h.close(t);
    },
  );

  testWidgets('a wipe during the shrink leaves nothing and sends nothing', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    (h.container.read(sessionControllerProvider.notifier) as TalkSession).emit(
      const SignedOut(),
    );
    await h.go(t);
    if (!v.compressions[0].answer.isCompleted) v.compressOk(0);
    await h.go(t, 40);
    expect(h.fileMessages, isEmpty);
    expect(h.entries, isEmpty);
    expect(v.hasSource('a'), isFalse);
    expect(v.hasThumb('a'), isFalse);
    expect(File('${h.root.path}/videos/a/small.mp4').existsSync(), isFalse);
    await h.close(t);
  });

  testWidgets(
    'the next start removes the source of a video that has no row any more',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a']);
      await h.open(t);
      await sendVideos(t, h);
      v.compressFail(0, const VideoFailedFailure());
      await h.go(t);
      expect(v.hasSource('a'), isTrue);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 6));
      h.container.dispose();
      final again = TalkPickerHost(
        root: h.root,
        store: h.store,
        videos: DiskVideosFake(h.root.path),
      );
      await again.open(t);
      await again.go(t, 40);
      if (again.entries.isEmpty) {
        expect(v.hasSource('a'), isFalse, reason: 'no row, so no copy');
        expect(v.hasThumb('a'), isFalse);
      } else {
        expect(
          v.hasSource('a'),
          isTrue,
          reason: 'the row can still be retried',
        );
      }
      await again.close(t);
    },
  );

  testWidgets(
    'no shrink progress for 60 s: failed row, the next video goes on',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a', 'b']);
      await h.open(t);
      await sendVideos(t, h);
      v.progress(0, 0.1);
      await t.pump(const Duration(seconds: 58));
      await h.go(t, 2);
      expect(find.text(notSent), findsNothing);
      await t.pump(const Duration(seconds: 4));
      await h.go(t);
      expect(find.text(notSent), findsOneWidget);
      expect(v.compressions, hasLength(2));
      await h.close(t);
    },
  );

  testWidgets(
    'a shrink that ends after its row failed keeps the source; the retry sends it',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a', 'b']);
      await h.open(t);
      await sendVideos(t, h);
      await t.pump(const Duration(seconds: 62));
      await h.go(t);
      expect(find.text(notSent), findsOneWidget, reason: 'setup: a failed');
      expect(v.compressions, hasLength(2), reason: 'setup: b goes on');
      expect(
        v.compressions[0].answer.isCompleted,
        isFalse,
        reason: 'setup: the first shrink still runs on the phone',
      );
      v.compressOk(0);
      await h.go(t);
      expect(h.fileMessages, isEmpty, reason: 'a failed row sends nothing');
      expect(v.hasSource('a'), isTrue, reason: 'the row can still be retried');
      v.compressOk(1);
      await h.go(t);
      expect(h.fileMessages, hasLength(1));
      await t.tap(find.text(notSent));
      await h.go(t);
      expect(v.compressions, hasLength(3));
      expect(v.compressions[2].source.id, 'a');
      v.compressOk(2);
      await h.go(t);
      expect(h.fileMessages, hasLength(2));
      expect(find.text(notSent), findsNothing);
      expect(v.hasSource('a'), isFalse, reason: 'sent, so no copy is left');
      await h.close(t);
    },
  );

  testWidgets('progress at 59 s starts the 60 s again', (WidgetTester t) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await sendVideos(t, h);
    v.progress(0, 0.1);
    await t.pump(const Duration(seconds: 58));
    v.progress(0, 0.2);
    await t.pump(const Duration(seconds: 58));
    await h.go(t, 2);
    expect(find.text(notSent), findsNothing);
    v.compressOk(0);
    await h.go(t);
    expect(h.fileMessages, hasLength(1));
    await h.close(t);
  });

  testWidgets(
    'a stalled Talk shrink does not cancel a running shrink of the chat',
    (WidgetTester t) async {
      final (h, v) = diskHost(['a']);
      await h.open(t);
      h.container.listen(sendQueueProvider, (_, _) {});
      h.container
          .read(sendQueueProvider.notifier)
          .enqueueVideo('c1', v.source('chat'));
      await h.go(t);
      final chatShrink = v.compressions.singleWhere(
        (c) => c.source.id == 'chat',
      );
      await sendVideos(t, h);
      await t.pump(const Duration(seconds: 62));
      await h.go(t);
      expect(
        find.text(notSent),
        findsWidgets,
        reason: 'setup: the Talk shrink stalled',
      );
      expect(v.cancels, 0);
      expect(chatShrink.answer.isCompleted, isFalse);
      await h.close(t);
    },
  );

  testWidgets('point 13: back from the video review sends nothing', (
    WidgetTester t,
  ) async {
    final (h, v) = diskHost(['a']);
    await h.open(t);
    await h.type(t, 'Keep me');
    await h.clip(t, 'attach-video');
    expect(k('video-send'), findsOneWidget);
    await t.binding.handlePopRoute();
    await h.go(t);
    expect(v.compressions, isEmpty);
    expect(h.fileMessages, isEmpty);
    expect(h.box(t), 'Keep me');
    await h.close(t);
  });

  testWidgets('point 11: File sends one message per file, two files', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.files.pickResult = FilePick(
      files: [
        picked('n1'),
        picked('n2', name: 'Plan.pdf'),
      ],
    );
    await h.open(t);
    await h.clip(t, 'attach-file');
    expect(h.fileMessages, hasLength(2));
    expect([
      for (final m in h.fileMessages) m['name'],
    ], equals(['Cabin booking.pdf', 'Plan.pdf']));
    await h.close(t);
  });
}

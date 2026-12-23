import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../../support/attach_flow.dart' show tick;
import '../../../support/fakes.dart' show photoPng;
import '../../../support/talk_picker_host.dart';
import '../../../support/video_fakes.dart' show videoSource;
import 'admin_talk_computer_photo_test.dart'
    show arrive, photoItem, picture, realPng;

final pages =
    <
      String,
      ({Finder mark, Future<void> Function(WidgetTester, TalkPickerHost) show})
    >{
      'photo grid': (
        mark: find.byKey(const ValueKey('sheet-photo-p0')),
        show: (t, h) async {
          await h.type(t, 'Look here');
          await h.clip(t, 'attach-photo');
          await tick(t, ['p0']);
        },
      ),
      'caption page': (
        mark: find.byKey(const ValueKey('preview-caption')),
        show: (t, h) async {
          await h.type(t, 'Look here');
          await h.clip(t, 'attach-photo');
          await h.tap(t, 'sheet-photo-p0');
        },
      ),
      'video review': (
        mark: find.byKey(const ValueKey('video-send')),
        show: (t, h) async {
          h.videos.pickResult = VideoPick(videos: [videoSource('a')]);
          await h.clip(t, 'attach-video');
        },
      ),
      'big computer photo': (
        mark: find.byType(InteractiveViewer),
        show: (t, h) async {
          h.transfer.receiveResult = Ok(await realPng(t, h));
          await arrive(t, h, photoItem());
          await h.go(t, 40);
          await t.tap(picture);
          await h.go(t, 40);
        },
      ),
    };

void main() {
  group('Group 1: real lock closes page', () {
    for (final entry in pages.entries) {
      testWidgets(
        '${entry.key}: a real lock closes it; nothing is readable, nothing is sent',
        (WidgetTester t) async {
          final h = TalkPickerHost();
          await h.open(t);
          await entry.value.show(t, h);
          expect(entry.value.mark, findsWidgets, reason: 'setup');
          h.unlock.result = AdminUnlockResult.cancelled;
          await h.away(t, const Duration(minutes: 2, seconds: 5));
          expect(h.unlocked, isFalse, reason: 'setup: locked');
          await h.back(t);
          await h.go(t, 40);
          expect(
            h.unlock.calls,
            greaterThan(1),
            reason: 'setup: asked again and refused',
          );
          expect(entry.value.mark, findsNothing);
          expect(find.text('Look here'), findsNothing);
          expect(
            find.byType(Image),
            findsNothing,
            reason: 'no photo is readable',
          );
          expect(h.transfer.asks, isEmpty);
          expect(h.fileMessages, isEmpty);
          expect(h.videos.compressions, isEmpty);
          expect(t.takeException(), isNull);
          await h.close(t);
        },
      );
    }
  });

  group('Group 2: back after 1 min 50 s', () {
    for (final entry in pages.entries.where(
      (e) => e.key != 'big computer photo',
    )) {
      testWidgets(
        '${entry.key}: back after 1 min 50 s everything is still there and goes out once',
        (WidgetTester t) async {
          final h = TalkPickerHost();
          await h.open(t);
          await entry.value.show(t, h);
          await h.away(t, const Duration(minutes: 1, seconds: 50));
          await h.back(t);
          expect(h.unlocked, isTrue);
          expect(h.unlock.calls, 1);
          expect(entry.value.mark, findsWidgets);
          // send
          if (entry.key == 'photo grid') {
            await h.tap(t, 'sheet-send');
          } else if (entry.key == 'caption page') {
            await h.tap(t, 'preview-send');
          } else if (entry.key == 'video review') {
            await h.tap(t, 'video-send');
          }
          if (entry.key == 'video review') {
            h.videos.compressOk(0);
            await h.go(t);
          }
          expect(h.fileMessages, hasLength(1));
          if (entry.key != 'video review') {
            expect(h.fileMessages.single['caption'], 'Look here');
          }
          await h.close(t);
        },
      );
    }
  });

  testWidgets('videos chosen after a real lock are dropped', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    h.videos.heldPick = Completer<VideoPick>();
    await h.clip(t, 'attach-video');
    expect(h.videos.picks, 1, reason: 'setup');
    h.unlock.result = AdminUnlockResult.cancelled;
    await h.away(t, const Duration(minutes: 2, seconds: 5));
    await h.back(t);
    h.videos.heldPick!.complete(VideoPick(videos: [videoSource('a')]));
    await h.go(t, 40);
    expect(find.byKey(const ValueKey('video-send')), findsNothing);
    expect(h.videos.compressions, isEmpty);
    expect(h.transfer.asks, isEmpty);
    expect(h.fileMessages, isEmpty);
    expect(t.takeException(), isNull);
    await h.close(t);
  });

  testWidgets('a camera photo taken after a real lock is dropped', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.picker.shot = PickedImage(
      bytes: Uint8List.fromList([...photoPng, 7]),
      contentType: 'image/png',
      extension: 'png',
      preview: photoPng,
    );
    await h.open(t);
    await h.type(t, 'Look here');
    await h.clip(t, 'attach-photo');
    h.picker.hold();
    await h.tap(t, 'sheet-camera');
    expect(h.picker.cameraCalls, 1, reason: 'setup');
    h.unlock.result = AdminUnlockResult.cancelled;
    await h.away(t, const Duration(minutes: 2, seconds: 5));
    await h.back(t);
    h.picker.release();
    await h.go(t, 40);
    expect(h.transfer.asks, isEmpty);
    expect(h.fileMessages, isEmpty);
    expect(find.text('Look here'), findsNothing);
    expect(t.takeException(), isNull);
    await h.close(t);
  });
}

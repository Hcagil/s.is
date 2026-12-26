// test/features/admin_panels/presentation/admin_own_folder_copies_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_copies.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/disk_videos_fake.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/video_gallery_fakes.dart';
import 'admin_talk_picker_video_test.dart' show sendVideos;
import 'admin_talk_picture_card_test.dart' show sendPhoto;

void allInOwnFolder(OwnFolderPhone p, TalkPickerHost h) {
  expect(p.copies, isNotEmpty, reason: 'setup: a copy was made');
  expect(p.copies.where((c) => !c.startsWith('admin/')), isEmpty);
  for (final a in h.transfer.asks) {
    expect(a.srcPath, startsWith('${p.admin.path}/'));
  }
  expect(p.chatFile.existsSync(), isTrue);
}

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a photo: every copy lies in the own folder', (
    WidgetTester t,
  ) async {
    final p = OwnFolderPhone();
    final chat = DiskVideosFake(p.files.path);
    final h = TalkPickerHost(root: p.files, videos: chat, extra: p.extra);
    await h.open(t);
    await sendPhoto(t, h);
    expect(h.fileMessages, hasLength(1));
    allInOwnFolder(p, h);
    expect(t.takeException(), isNull);
    await h.close(t);
  });

  testWidgets('a picked file: every copy lies in the own folder', (
    WidgetTester t,
  ) async {
    final p = OwnFolderPhone();
    final chat = DiskVideosFake(p.files.path);
    final h = TalkPickerHost(root: p.files, videos: chat, extra: p.extra);
    await h.open(t);
    await h.clip(t, 'attach-file');
    await h.go(t);
    expect(h.files.picks, 0, reason: 'not the chooser of the chat');
    expect(h.fileMessages, hasLength(1));
    allInOwnFolder(p, h);
    expect(t.takeException(), isNull);
    await h.close(t);
  });

  testWidgets(
    'a video: the copy, its small picture and the shrunk video lie in the own folder',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final chat = DiskVideosFake(p.files.path);
      p.videos.pickResult = VideoPick(videos: [p.videos.source('a')]);
      chat.pickResult = const VideoPick();
      final h = TalkPickerHost(root: p.files, videos: chat, extra: p.extra);
      await h.open(t);
      await sendVideos(t, h);
      expect(
        chat.compressions,
        isEmpty,
        reason: 'not shrunk in the folder of the chat',
      );
      expect(p.videos.compressions, hasLength(1));
      p.videos.compressOk(0);
      await h.go(t);
      expect(h.fileMessages, hasLength(1));
      allInOwnFolder(p, h);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets('the video grid copies into the own folder', (
    WidgetTester t,
  ) async {
    final p = OwnFolderPhone();
    final chat = DiskVideosFake(p.files.path);
    final chatGrid = VideoGalleryFake(videos: galleryVideos(3));
    final own = VideoGalleryFake(videos: galleryVideos(3));
    final h = TalkPickerHost(
      root: p.files,
      videos: chat,
      videoGallery: chatGrid,
      extra: [...p.extra, adminVideoGalleryProvider.overrideWithValue(own)],
    );
    await h.open(t);
    await h.clip(t, 'attach-video');
    await h.tap(t, 'video-grid-v0');
    await h.tap(t, 'video-send');
    expect(chatGrid.prepares, isEmpty, reason: 'not the grid of the chat');
    expect(own.prepares, hasLength(1));
    own.prepares.single.answer.complete(
      VideoPick(videos: [p.videos.source('a')]),
    );
    await h.go(t);
    expect(p.videos.compressions, hasLength(1));
    p.videos.compressOk(0);
    await h.go(t);
    expect(h.fileMessages, hasLength(1));
    allInOwnFolder(p, h);
    expect(t.takeException(), isNull);
    await h.close(t);
  });

  test('a file of a normal chat lies directly under files', () async {
    final p = OwnFolderPhone();
    final path = await FlutterDeviceFiles().pathFor('m2', 'a.pdf');
    expect(path, '${p.files.path}/m2/a.pdf');
  });

  test('sign-out clears files with the own folder in it', () async {
    final p = OwnFolderPhone();
    final own = File('${p.admin.path}/x/b.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('b');
    await FlutterDeviceFiles().clear();
    expect(own.existsSync(), isFalse);
    expect(p.admin.existsSync(), isFalse);
    expect(p.chatFile.existsSync(), isFalse);
  });

  test('clearing the own folder leaves the files of the chat', () async {
    final p = OwnFolderPhone();
    final own = File('${p.admin.path}/x/b.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('b');
    await FlutterDeviceFiles(folder: 'files/admin').clear();
    expect(own.existsSync(), isFalse);
    expect(p.admin.existsSync(), isFalse);
    expect(p.chatFile.existsSync(), isTrue);
  });
}

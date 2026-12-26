// Photos, albums, videos, voice notes and files that arrived locked, in the
// real chat screen: small copy, viewer, download with progress, playback from
// the opened file, auto-download, and nowhere a link to the server or the
// file's key in a name. Fakes only at the repository boundary; how a locked
// file is fetched and opened is covered by the locked files tests.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/shared_contact.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:sis/features/chat/presentation/photo_viewer.dart';

import '../../support/fakes.dart';
import '../../support/file_fakes.dart';
import '../../support/location_fakes.dart';
import '../../support/video_chat.dart';
import '../../support/video_fakes.dart';
import '../../support/voice_fakes.dart';

final _key = '${'K' * 43}=';
String pathOf(String id) => 'c1/$id.bin#k=$_key';

Message locked(
  String id, {
  AttachedFile? file,
  String body = '',
  String? group,
  String? replyTo,
  int minute = 0,
}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'u2',
  body: body,
  createdAt: DateTime.now().subtract(Duration(minutes: 30 - minute)),
  attachmentPath: pathOf(id),
  file: file,
  photoGroup: group,
  replyTo: replyTo,
  sealed: 'hash',
);

const voiceFile = AttachedFile(
  name: 'Note.m4a',
  mime: voiceMime,
  size: 9000,
  durationMs: 41000,
);
const clip = AttachedFile(
  name: 'clip.mp4',
  mime: videoMime,
  size: 5000,
  durationMs: 9000,
);
const plan = AttachedFile(name: 'plan.pdf', mime: 'application/pdf', size: 70);

/// No link was asked for, and no key on screen holds the file's key.
void clean(WidgetTester t, ChatFake chat) {
  expect(chat.urlRequests, isEmpty);
  for (final w in t.allWidgets) {
    if (w.key case final ValueKey<Object?> key) {
      expect('${key.value}', isNot(contains(_key)), reason: '$key');
    }
  }
}

void main() {
  const wifi = NetworkKind.wifi;

  testWidgets('photo: the bubble takes the small copy, a tap opens the whole '
      'one, and the server is not asked for a preview', (t) async {
    final chat = world()..messagesResult = Ok([locked('p1', body: 'the sea')]);
    chat.storedObjects.add(pathOf('p1'));
    chat.thumbBytes[pathOf('p1')] = pngBytes;
    await pumpVideoChat(t, chat, probe: ProbeFake(wifi));

    expect(byKey('attachment-c1/p1.bin'), findsOneWidget);
    expect(byKey('attachment-image'), findsOneWidget);
    expect(find.text('the sea'), findsOneWidget);
    expect(chat.thumbRequests, [pathOf('p1')]);
    expect(chat.bytesRequests, isEmpty, reason: 'only the small copy');
    expect(chat.previewCalls.expand((e) => e), isEmpty);
    clean(t, chat);

    await t.tap(byKey('attachment-c1/p1.bin'));
    await frames(t);
    expect(find.byType(PhotoViewer), findsOneWidget);
    expect(byKey('viewer-image-c1/p1.bin'), findsOneWidget);
    expect(chat.bytesRequests, [pathOf('p1')]);
    clean(t, chat);
  });

  testWidgets('photo: auto-download off waits for a tap', (t) async {
    final chat = world()..messagesResult = Ok([locked('p1')]);
    chat.storedObjects.add(pathOf('p1'));
    chat.thumbBytes[pathOf('p1')] = pngBytes;
    await pumpVideoChat(t, chat, probe: ProbeFake(NetworkKind.roaming));
    expect(chat.thumbRequests, isEmpty);
    expect(byKey('attachment-download-p1'), findsOneWidget);
    await t.tap(byKey('attachment-c1/p1.bin'));
    await frames(t);
    expect(chat.thumbRequests, [pathOf('p1')]);
    expect(byKey('attachment-image'), findsOneWidget);
  });

  testWidgets('album: one grid; the viewer pages through its photos and skips '
      'the sticker and the file beside it', (t) async {
    final chat = world()
      ..messagesResult = Ok([
        locked('f1', file: plan, minute: 1),
        locked('p1', group: 'g', minute: 2),
        locked('p2', group: 'g', minute: 3),
        Message(
          id: 's1',
          conversationId: 'c1',
          senderId: 'u2',
          body: '',
          createdAt: DateTime.now(),
          stickerId: 'theirs',
          attachmentPath: pathOf('s1'),
          sealed: 'hash',
        ),
      ]);
    for (final id in ['p1', 'p2', 's1']) {
      chat.storedObjects.add(pathOf(id));
      chat.thumbBytes[pathOf(id)] = pngBytes;
    }
    await pumpVideoChat(t, chat, probe: ProbeFake(wifi));
    expect(byKey('album-p1'), findsOneWidget);
    expect(chat.thumbRequests, unorderedEquals([pathOf('p1'), pathOf('p2')]));
    clean(t, chat);
    await t.tapAt(t.getTopRight(byKey('album-p1')) + const Offset(-20, 20));
    await frames(t);
    final viewer = t.widget<PhotoViewer>(find.byType(PhotoViewer));
    expect(viewer.paths, unorderedEquals([pathOf('p1'), pathOf('p2')]));
    expect(viewer.paths[viewer.initialIndex], pathOf('p2'));
    clean(t, chat);
  });

  testWidgets('video: cover from the locked .t, download with progress, then '
      'played and shared from the opened file', (t) async {
    final chat = world()..messagesResult = Ok([locked('v1', file: clip)]);
    final cover = 'c1/v1.bin.t#k=$_key';
    chat.storedObjects.add(cover);
    final devices = DeviceFilesFake();
    final repo = FileRepoFake(devices: devices);
    final player = VideoPlaybackFactoryFake();
    final sharer = VideoSharerFake();
    final c = await pumpVideoChat(
      t,
      chat,
      devices: devices,
      repo: repo,
      playback: player,
      sharer: sharer,
    );
    expect(chat.bytesRequests, [cover]);
    expect(repo.downloads, isEmpty);

    await t.tap(byKey('video-ring-v1'));
    await frames(t);
    expect(repo.downloads.single.attachmentPath, pathOf('v1'));
    expect(repo.downloads.single.destPath, '/app/files/v1/clip.mp4');
    expect(repo.downloads.single.expectedSize, 5000);
    repo.progress(0, 0.42);
    await frames(t);
    expect(c.read(fileDownloadsProvider)['v1'], 0.42);
    expect(find.text('42%'), findsOneWidget);
    expect(player.made, isEmpty, reason: 'nothing to play yet');

    repo.downloadOk(0);
    await frames(t);
    if (player.made.isEmpty) {
      await t.tap(byKey('video-play-v1'));
      await frames(t);
    }
    expect(player.made.single.openedPath, '/app/files/v1/clip.mp4');
    clean(t, chat);
    await t.tap(byKey('video-share'));
    await frames(t);
    expect(sharer.shared, ['/app/files/v1/clip.mp4']);
    await noticeGone(t);
  });

  testWidgets('voice note: on Wi-Fi it comes by itself, then plays from the '
      'phone, faster too', (t) async {
    final chat = world()..messagesResult = Ok([locked('v1', file: voiceFile)]);
    final devices = DeviceFilesFake();
    final repo = FileRepoFake(devices: devices);
    final player = VoicePlaybackFactoryFake();
    await pumpVideoChat(
      t,
      chat,
      devices: devices,
      repo: repo,
      probe: ProbeFake(wifi),
      extra: voiceOverrides(playback: player),
    );
    expect(repo.downloads.single.attachmentPath, pathOf('v1'));
    repo.downloadOk(0);
    await frames(t);
    await t.tap(byKey('voice-play-v1'));
    await frames(t);
    expect(player.made.last.openedPath, '/app/files/v1/Note.m4a');
    expect(player.made.last.calls, contains('play'));
    await t.tap(byKey('voice-speed-v1'));
    await frames(t);
    expect(player.made.last.speed, 1.5);
    clean(t, chat);
    await noticeGone(t);
  });

  testWidgets('file: a refused download says so and can be tried again; then '
      'it opens from the phone', (t) async {
    final chat = world()..messagesResult = Ok([locked('f1', file: plan)]);
    final devices = DeviceFilesFake();
    final repo = FileRepoFake(devices: devices);
    await pumpVideoChat(t, chat, devices: devices, repo: repo);
    expect(find.text('plan.pdf'), findsWidgets);
    await t.tap(byKey('file-ring-f1'));
    await frames(t);
    repo.downloadFail(
      0,
      const NetworkFailure('No connection', retryable: true),
    );
    await frames(t);
    expect(find.text('No connection'), findsOneWidget);
    await noticeGone(t);
    await t.tap(byKey('file-ring-f1'));
    await frames(t);
    repo.downloadOk(1);
    await frames(t);
    if (devices.opened.isEmpty) {
      await t.tap(byKey('file-tile-f1'));
      await frames(t);
    }
    expect(devices.opened, ['/app/files/f1/plan.pdf']);
    clean(t, chat);
    await noticeGone(t);
  });

  testWidgets('replies quote what was answered, and a later caption shows', (
    t,
  ) async {
    final chat = world()
      ..messagesResult = Ok([
        locked('p1', minute: 1),
        locked('v1', file: voiceFile, minute: 2),
        for (final (i, id) in ['p1', 'v1'].indexed)
          Message(
            id: 'r$i',
            conversationId: 'c1',
            senderId: 'u2',
            body: 'answer $i',
            createdAt: DateTime.now().subtract(Duration(minutes: 5 - i)),
            replyTo: id,
          ),
      ]);
    chat.storedObjects.add(pathOf('p1'));
    chat.thumbBytes[pathOf('p1')] = pngBytes;
    await pumpVideoChat(t, chat, probe: ProbeFake(wifi));
    Finder quote(String id, String text) => find.descendant(
      of: byKey('message-$id'),
      matching: find.textContaining(text),
    );
    expect(quote('r0', 'Photo'), findsOneWidget);
    expect(quote('r1', 'Voice'), findsOneWidget);

    chat.deliver(locked('p1', body: 'now with words', minute: 1));
    await frames(t);
    expect(find.textContaining('now with words'), findsWidgets);
    expect(byKey('attachment-image'), findsOneWidget, reason: 'photo stays');
  });

  testWidgets('a place and a contact show as their cards', (t) async {
    final contact = SharedContact.clean('Ali Example', '+90 555 000 00 00');
    Message m(String id, {String body = '', SharedLocation? at}) => Message(
      id: id,
      conversationId: 'c1',
      senderId: 'u2',
      body: body,
      createdAt: DateTime.now(),
      contact: at == null,
      location: at,
      sealed: 'hash',
    );
    final chat = world()
      ..messagesResult = Ok([
        m('k1', body: contact.body),
        m(
          'l1',
          at: SharedLocation.clean(
            lat: 41,
            lng: 29,
            name: 'Harbour',
            address: 'Quay street 1',
          ),
        ),
      ]);
    await pumpVideoChat(t, chat, extra: locationOverrides());
    expect(find.text('Ali Example'), findsOneWidget);
    expect(byKey('test-preview-41.0,29.0'), findsOneWidget);
    expect(find.text('Harbour'), findsOneWidget);
    expect(find.text('Quay street 1'), findsOneWidget);
    clean(t, chat);
    await noticeGone(t);
  });
}

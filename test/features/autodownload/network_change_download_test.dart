import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/fakes.dart';
import '../../support/file_fakes.dart';
import '../chat/file_card_test.dart' show pumpChat, world, frames;

import 'package:sis/core/failure.dart';

class _Network extends ProbeFake {
  _Network(super.kind);
  final _c = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => _c.stream;
  void switchTo(NetworkKind? n) {
    kind = n;
    _c.add(null);
  }

  void switchSilently(NetworkKind? n) {
    kind = n;
  }
}

final settings = const AutoDownloadSettings()
    .withKinds(NetworkKind.wifi, {
      MediaKind.photos,
      MediaKind.videos,
      MediaKind.audio,
      MediaKind.documents,
    })
    .withKinds(NetworkKind.mobile, <MediaKind>{})
    .withKinds(NetworkKind.roaming, <MediaKind>{});

Future<(ChatFake, FileRepoFake, _Network)> start(
  WidgetTester t,
  NetworkKind kind,
) async {
  final chat = world()..messagesResult = const Ok([]);
  final devices = DeviceFilesFake();
  final repo = FileRepoFake(devices: devices);
  final n = _Network(kind);
  await pumpChat(
    t,
    chat,
    repo: repo,
    devices: devices,
    probe: n,
    settings: settings,
  );
  return (chat, repo, n);
}

Future<void> arrive(WidgetTester t, ChatFake chat, String id) async {
  for (final Message m in [
    fileMessage(id),
    fileMessage('v$id', name: 'clip.mp4', mime: 'video/mp4'),
    fileMessage('a$id', name: 'voice.m4a', mime: 'audio/mp4', durationMs: 4000),
  ]) {
    chat.deliver(m);
  }
  await frames(t);
}

void main() {
  testWidgets('control: on Wi‑Fi a new file, video and voice note download', (
    t,
  ) async {
    final (chat, repo, n) = await start(t, NetworkKind.wifi);
    await arrive(t, chat, '1');
    expect(repo.downloads, hasLength(3));
  });

  testWidgets('control: opened on mobile, nothing downloads', (t) async {
    final (chat, repo, n) = await start(t, NetworkKind.mobile);
    await arrive(t, chat, '1');
    expect(repo.downloads, isEmpty);
  });

  for (final to in [NetworkKind.mobile, NetworkKind.roaming]) {
    testWidgets(
      'Wi‑Fi -> ${to.name} with the chat open: nothing new downloads',
      (t) async {
        final (chat, repo, n) = await start(t, NetworkKind.wifi);
        await arrive(t, chat, '1');
        expect(repo.downloads, hasLength(3));
        n.switchTo(to);
        await frames(t);
        await arrive(t, chat, '2');
        expect(repo.downloads, hasLength(3));
      },
    );
  }

  testWidgets('mobile -> Wi‑Fi with the chat open: new ones download', (
    t,
  ) async {
    final (chat, repo, n) = await start(t, NetworkKind.mobile);
    await arrive(t, chat, '1');
    expect(repo.downloads, isEmpty);
    n.switchTo(NetworkKind.wifi);
    await frames(t);
    // the three files that waited start too
    expect(repo.downloads, hasLength(3));
    await arrive(t, chat, '2');
    expect(repo.downloads, hasLength(6));
  });

  for (final to in [NetworkKind.mobile, NetworkKind.roaming]) {
    testWidgets(
      'Wi‑Fi -> ${to.name} with no change event: a file not started yet does not download',
      (t) async {
        final (chat, repo, n) = await start(t, NetworkKind.wifi);
        await arrive(t, chat, '1');
        expect(repo.downloads, hasLength(3));
        n.switchSilently(to);
        await frames(t);
        await arrive(t, chat, '2');
        expect(repo.downloads, hasLength(3));
      },
    );
  }

  testWidgets(
    'back from background on mobile, no change event: nothing new downloads',
    (t) async {
      final (chat, repo, n) = await start(t, NetworkKind.wifi);
      await arrive(t, chat, '1');
      expect(repo.downloads, hasLength(3));

      // Simulate app going to background
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);

      // Switch network silently while background
      n.switchSilently(NetworkKind.mobile);

      // Simulate app coming back to foreground
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await frames(t);
      await arrive(t, chat, '2');
      expect(repo.downloads, hasLength(3));
    },
  );
}

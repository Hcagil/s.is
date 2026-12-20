import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sis/features/chat/presentation/video_card.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../support/file_fakes.dart';
import '../../support/l10n.dart';
import '../../support/video_chat.dart';
import '../../support/video_fakes.dart';

void main() {
  group('VideoCard cancel visibility', () {
    testWidgets('C1 cancel shows while compressing in the normal chat', (
      WidgetTester t,
    ) async {
      final repo = FileRepoFake(devices: DeviceFilesFake());
      final videos = DeviceVideosFake();
      final chat = world();
      final container = await pumpVideoChat(
        t,
        chat,
        repo: repo,
        videos: videos,
      );
      await frames(t);

      // Enqueue video
      container
          .read(sendQueueProvider.notifier)
          .enqueueVideo('c1', videoSource('v1'));
      await frames(t);

      // Compressing 0%
      expect(find.byKey(const Key('video-v1')), findsOneWidget);
      expect(find.text(l10nEn.videoCompressing(0)), findsOneWidget);
      expect(find.byKey(const Key('video-cancel-v1')), findsOneWidget);
    });

    testWidgets('C2 canCancel false hides it on the same message', (
      WidgetTester t,
    ) async {
      final repo = FileRepoFake(devices: DeviceFilesFake());
      final videos = DeviceVideosFake();
      final chat = world();
      final container = await pumpVideoChat(
        t,
        chat,
        repo: repo,
        videos: videos,
      );
      await frames(t);

      // Enqueue video
      container
          .read(sendQueueProvider.notifier)
          .enqueueVideo('c1', videoSource('v1'));
      await frames(t);

      // Grab the message from the queue
      final m = container.read(sendQueueProvider)['c1']!.first;

      // Render VideoCard with canCancel: false
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: sisTheme(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: VideoCard(
                message: m,
                radius: 8,
                boxless: false,
                time: const SizedBox(),
                canCancel: false,
              ),
            ),
          ),
        ),
      );
      await frames(t);

      expect(find.byKey(const Key('video-v1')), findsOneWidget);
      expect(find.byKey(const Key('video-cancel-v1')), findsNothing);
    });

    testWidgets('C3 canCancel true shows cancel button', (
      WidgetTester t,
    ) async {
      final repo = FileRepoFake(devices: DeviceFilesFake());
      final videos = DeviceVideosFake();
      final chat = world();
      final container = await pumpVideoChat(
        t,
        chat,
        repo: repo,
        videos: videos,
      );
      await frames(t);

      // Enqueue video
      container
          .read(sendQueueProvider.notifier)
          .enqueueVideo('c1', videoSource('v1'));
      await frames(t);

      // Grab the message from the queue
      final m = container.read(sendQueueProvider)['c1']!.first;

      // Render VideoCard with canCancel: true
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: sisTheme(Brightness.light),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: VideoCard(
                message: m,
                radius: 8,
                boxless: false,
                time: const SizedBox(),
                canCancel: true,
              ),
            ),
          ),
        ),
      );
      await frames(t);

      expect(find.byKey(const Key('video-v1')), findsOneWidget);
      expect(find.byKey(const Key('video-cancel-v1')), findsOneWidget);
    });
  });
}

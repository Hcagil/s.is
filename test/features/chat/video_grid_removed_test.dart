import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/video.dart';
import 'package:sis/features/chat/presentation/video_grid_page.dart';

import '../../support/l10n.dart';
import '../../support/video_gallery_fakes.dart';
import '../../support/disk_videos_fake.dart';

/// Harness
typedef GridResult = ({VideoPick pick, bool phonePicker});

class Opened {
  bool done = false;
  GridResult? result;
}

Future<Opened> openGrid(
  WidgetTester t,
  VideoGalleryFake g,
  DiskVideosFake v,
) async {
  t.view.physicalSize = const Size(411, 891);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final opened = Opened();
  final below = MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('page below')),
      body: Builder(
        builder: (context) => TextButton(
          key: const ValueKey('open-grid'),
          onPressed: () async {
            opened.result = await showVideoGrid(context);
            opened.done = true;
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        videoGalleryProvider.overrideWithValue(g),
        deviceVideosProvider.overrideWithValue(v),
      ],
      child: localizedApp(
        locale: const Locale('en'),
        theme: sisTheme(Brightness.light),
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open-below'),
            onPressed: () => Navigator.of(context).push(below),
            child: const Text('home page'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.byKey(const ValueKey('open-below')));
  await settle(t);
  await t.tap(find.byKey(const ValueKey('open-grid')));
  await settle(t);
  return opened;
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Finder k(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets(
    'the page is taken away while the videos are copied: the page below stays and every copy is deleted',
    (WidgetTester t) async {
      final g = VideoGalleryFake(videos: galleryVideos(3));
      final root = Directory.systemTemp.createTempSync('grid_removed');
      addTearDown(() => root.deleteSync(recursive: true));
      final v = DiskVideosFake(root.path);

      await openGrid(t, g, v);
      await settle(t);
      await t.tap(k('video-grid-v0'));
      await t.pump();
      await settle(t);
      await t.tap(k('video-send'));
      await t.pump();
      await settle(t);

      final a = v.source('a');
      final b = v.source('b');
      expect(v.hasSource('a'), isTrue, reason: 'setup: a exists');
      expect(v.hasSource('b'), isTrue, reason: 'setup: b exists');
      expect(v.hasThumb('a'), isTrue, reason: 'setup: a thumb');
      expect(v.hasThumb('b'), isTrue, reason: 'setup: b thumb');

      // take the grid away while copying
      final ctx = t.element(find.byKey(const ValueKey('video-send')));
      Navigator.of(ctx).removeRoute(ModalRoute.of(ctx)!);

      expect(g.prepares, hasLength(1), reason: 'setup: copying');
      // complete the copy without pumping
      g.prepares.single.answer.complete(VideoPick(videos: [a, b]));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      await settle(t);

      expect(find.text('page below'), findsOneWidget);
      await settle(t);
      await settle(t);
      expect(
        find.text('home page'),
        findsNothing,
        reason: 'the page below was not closed',
      );
      expect(find.text('page below'), findsOneWidget);
      expect(find.byKey(const ValueKey('video-send')), findsNothing);
      expect(v.hasSource('a'), isFalse);
      expect(v.hasSource('b'), isFalse);
      expect(v.hasThumb('a'), isFalse);
      expect(v.hasThumb('b'), isFalse);
      expect(root.listSync(recursive: true).whereType<File>().isEmpty, isTrue);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'not taken away: the videos are handed over and no copy is deleted',
    (WidgetTester t) async {
      final g = VideoGalleryFake(videos: galleryVideos(3));
      final root = Directory.systemTemp.createTempSync('grid_not_removed');
      addTearDown(() => root.deleteSync(recursive: true));
      final v = DiskVideosFake(root.path);

      final opened = await openGrid(t, g, v);
      await settle(t);
      await t.tap(k('video-grid-v0'));
      await t.pump();
      await settle(t);
      await t.tap(k('video-send'));
      await t.pump();
      await settle(t);

      final a = v.source('a');
      final b = v.source('b');
      expect(v.hasSource('a'), isTrue, reason: 'setup: a exists');
      expect(v.hasSource('b'), isTrue, reason: 'setup: b exists');

      // complete the copy normally
      g.prepares.single.answer.complete(VideoPick(videos: [a, b]));
      await settle(t);

      expect(opened.done, isTrue);
      expect([for (final s in opened.result!.pick.videos) s.id], ['a', 'b']);
      expect(find.text('page below'), findsOneWidget);
      expect(v.hasSource('a'), isTrue);
      expect(v.hasSource('b'), isTrue);
      expect(v.discarded.isEmpty, isTrue);
    },
  );
}

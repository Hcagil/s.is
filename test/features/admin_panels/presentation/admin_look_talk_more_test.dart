import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/video_gallery_fakes.dart';
import '../application/admin_fakes.dart' show failResult;
import '../application/admin_file_fakes.dart' show testPointer;
import 'admin_talk_sending_line_test.dart' show clock;

/// One row of the chat list.
AdminItem conv(String id, String name, int seq) => AdminItem(
  id: 'c:$id',
  kind: 'talk',
  seq: seq,
  removed: false,
  fields: {
    'id': id,
    'topic': name,
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    'hist_at': 1,
  },
);
AdminItem file(String id, String name, String mime, String digit) => AdminItem(
  id: id,
  kind: 'file',
  seq: 2,
  removed: false,
  fields: {
    ...testPointer(
      path: '$talkBridge/${digit * 32}',
      name: name,
      mime: mime,
      conv: 'c1',
    ).toJson(),
    'kind': 'file',
    'v': 1,
    'media': mime.startsWith('video') ? 'video' : 'file',
  },
);

/// The computer sent [item]; the download ends with [result]. [uid] null: the direct way is not there yet.
Future<void> arrives(
  WidgetTester t,
  TakeBackHost h,
  AdminItem item,
  Result<String> result,
) async {
  h.transfer.receiveResult = result;
  await t.runAsync(() async {
    unawaited(
      h.container.read(adminFilesProvider.notifier).ingest([
        item,
      ], bridgeUid: talkBridge),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
  });
  await h.go(t);
}

Future<void> openChat(WidgetTester t, TakeBackHost h) async {
  await h.openTab(t, 'Talk');
  await h.tap(t, 'admin-conv-tile-c1');
  await h.go(t);
}

String write(TakeBackHost h, String name) =>
    (File('${h.root.path}/$name')..writeAsStringSync('# Notes')).path;

/// The page that slid up is white and round at the top.
Future<void> newLookSheet(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1)); // the page has slid up
  final m = t.widget<Material>(
    find
        .descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(Material),
        )
        .first,
  );
  expect(m.color!.toARGB32(), 0xffffffff);
  final r = (m.shape! as RoundedRectangleBorder).borderRadius as BorderRadius;
  expect(r.topLeft.x, 28);
  expect(r.topRight.x, 28);
}

void main() {
  setUpAll(loadAppFont);
  testWidgets('look 04: a long chat name shows whole, over several lines', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await h.computer(
      t,
      (seq) => [
        conv(
          'c2',
          'A longer name of a conversation that does not fit into one single line of the list at all, really',
          seq,
        ),
      ],
    );
    await h.openTab(t, 'Talk');
    final p = t.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text(
          'A longer name of a conversation that does not fit into one single line of the list at all, really',
        ),
        matching: find.byType(RichText),
      ),
    );
    expect(p.didExceedMaxLines, isFalse);
    expect(p.size.height, greaterThan(48));
    expect(p.overflow, isNot(TextOverflow.ellipsis));
    await h.close(t);
  });

  testWidgets('look 23: the chat list ends above the bottom buttons', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await h.computer(
      t,
      (seq) => [for (var i = 2; i <= 30; i++) conv('c$i', 'Chat $i', seq)],
    );
    await h.openTab(t, 'Talk');
    final list = find
        .ancestor(
          of: k('admin-conv-tile-c5'),
          matching: find.byType(Scrollable),
        )
        .first;
    final pos = t.state<ScrollableState>(list).position;
    pos.jumpTo(pos.maxScrollExtent);
    await h.go(t);
    final tiles = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('admin-conv-tile-'),
    );
    final lowest = [
      for (final e in tiles.evaluate())
        t.getRect(find.byWidget(e.widget)).bottom,
    ].reduce((a, b) => a > b ? a : b);
    expect(
      lowest,
      lessThanOrEqualTo(t.getRect(k('admin-bottom-bar')).top + 4.5),
    );
    await h.close(t);
  });

  testWidgets(
    'look 13: the computer is off: the line waits with a clock and the cloud is crossed out',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await openChat(t, h);
      h.repo.statusResult = const Err(NetworkFailure('x'));
      await h.send(t, 'my own words');
      for (var i = 0; i < 60; i++) {
        h.now = h.now.add(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
      }
      expect(clock, findsOneWidget);
      expect(find.text('Not sent'), findsNothing);
      final cloud = t.widget<Icon>(k('admin-conn-offline'));
      expect(cloud.icon, Icons.cloud_off_rounded);
      await h.close(t);
    },
  );

  testWidgets('look 15: report.pdf says that its download is waiting', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await arrives(
      t,
      h,
      file('fb', 'report.pdf', 'application/pdf', '2'),
      const Err(NetworkFailure('x')),
    );
    await openChat(t, h);
    // The app tries again and finds no direct way.
    await h.tap(t, 'admin-conn-cloud');
    await h.go(t);
    expect(
      find.text('Waiting for the direct connection. Downloads by itself.'),
      findsOneWidget,
    );
    await h.close(t);
  });

  testWidgets('look 60: a failed download says so and how to try again', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await arrives(
      t,
      h,
      file('fa', 'plan.pdf', 'application/pdf', '1'),
      const Err(NetworkFailure('x')),
    );
    await openChat(t, h);
    expect(find.text('Download failed. Tap to try again.'), findsOneWidget);
    await h.close(t);
  });

  testWidgets('look 28: a tapped video plays inside SIS, in English', (
    WidgetTester t,
  ) async {
    final h = TakeBackHost();
    await h.start(t);
    await arrives(
      t,
      h,
      file('fv', 'clip.mp4', 'video/mp4', '4'),
      Ok(write(h, 'clip.mp4')),
    );
    await openChat(t, h);
    await t.tap(k('video-fv'));
    await h.go(t, 40);
    expect(
      find.byWidgetPredicate((w) => '${w.runtimeType}' == 'VideoPlayerPage'),
      findsOneWidget,
    );
    expect(find.text('Share').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
    expect(h.files.opened, isEmpty, reason: 'no phone app');
    await h.close(t);
  });

  testWidgets(
    'look 35, 57: touch and hold notes.md: an English menu in the new look',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await arrives(
        t,
        h,
        file('fm', 'notes.md', 'text/markdown', '3'),
        Ok(write(h, 'notes.md')),
      );
      await openChat(t, h);
      await t.longPress(find.text('notes.md'));
      await h.go(t);
      expect(find.text('Share').hitTestable(), findsOneWidget);
      expect(find.text('Save to Downloads').hitTestable(), findsOneWidget);
      await newLookSheet(t);
      await h.close(t);
    },
  );

  testWidgets(
    'look 57: the three dots on an approved mock slide up a page in the new look',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      await h.press(t, approvedChip);
      await h.press(t, menuOf('f1'));
      expect(find.text('Take back approval'), findsOneWidget);
      await newLookSheet(t);
      await h.close(t);
    },
  );

  testWidgets(
    'look 59: a button that cannot be used yet is a plain grey outline',
    (WidgetTester t) async {
      final h = TalkPickerHost(
        videoGallery: VideoGalleryFake(videos: galleryVideos(3)),
      );
      await h.open(t);
      await h.clip(t, 'attach-video');
      List<Decoration> looks() => t
          .widgetList<DecoratedBox>(
            find.descendant(
              of: k('video-send'),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((w) => w.decoration)
          .toList();
      bool filled() => looks().any(
        (d) =>
            d is BoxDecoration &&
                (d.gradient != null || (d.color?.a ?? 0) > 0) ||
            d is ShapeDecoration &&
                (d.gradient != null || (d.color?.a ?? 0) > 0),
      );
      expect(filled(), isFalse);
      expect(
        looks().whereType<ShapeDecoration>().any(
          (d) =>
              d.shape is StadiumBorder &&
              (d.shape as StadiumBorder).side.style == BorderStyle.solid,
        ),
        isTrue,
        reason: 'the outline',
      );
      await h.tap(t, 'video-grid-v0');
      expect(filled(), isTrue, reason: 'usable now');
      await h.close(t);
    },
  );

  testWidgets(
    'a take-back the computer refuses turns the bar into Not sent with Try again',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.approve(t, 'f1');
      for (var i = 0; i < 10; i++) {
        h.now = h.now.add(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 1));
      }
      await h.takeBack(t, 'f1');
      expect(barSays('Taken back'), findsOneWidget, reason: 'setup');
      await h.computer(
        t,
        (seq) => [],
        results: [failResult(1, h.repo.nextUpSeq - 1, AdminAnswerCode.notOpen)],
      );
      expect(barSays('Taken back'), findsNothing);
      expect(barSays('Not sent. The approval still counts.'), findsOneWidget);
      expect(retryButton, findsOneWidget);
      await h.close(t);
    },
  );
}

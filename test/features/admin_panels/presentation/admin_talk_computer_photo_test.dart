import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/crop_fakes.dart' show png;
import '../../../support/talk_picker_host.dart';
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import 'admin_talk_picture_card_test.dart' show restart;

const id = 'f1';
final card = find.byKey(const ValueKey('admin-file-bubble-f1'));
final picture = find.descendant(
  of: card,
  matching: find.byKey(const ValueKey('attachment-image')),
);
final arrow = find.byKey(const ValueKey('attachment-download-f1'));
final fileRow = find.byKey(const ValueKey('file-f1'));

AdminItem photoItem({
  String name = 'shot.png',
  String mime = 'image/png',
  int? w = 80,
  int? h = 40,
  String media = 'image',
  String? caption = 'Sea',
  int exp = testNowSeconds + 86400,
}) => AdminItem(
  id: id,
  kind: 'file',
  seq: 2,
  removed: false,
  fields: {
    ...testPointer(name: name, mime: mime, conv: 'c1', exp: exp).toJson(),
    'kind': 'file',
    'v': 1,
    'media': media,
    'w': ?w,
    'h': ?h,
    'caption': ?caption,
  },
);

Future<void> arrive(WidgetTester t, TalkPickerHost h, AdminItem item) async {
  h.repo.fetchQueue = [
    [
      deltaRow(2, 2, cursor: 6, files: [item]),
    ],
  ];
  unawaited(h.container.read(adminPanelsProvider.notifier).refresh());
  await h.go(t);
}

Future<String> realPng(
  WidgetTester t,
  TalkPickerHost h, {
  String name = 'in.png',
}) async {
  final bytes = (await t.runAsync(() => png(80, 40)))!;
  File('${h.root.path}/$name').writeAsBytesSync(bytes);
  return '${h.root.path}/$name';
}

void main() {
  testWidgets(
    'while it is fetched the place has the shape of the photo and a tap does nothing',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      h.transfer.receiveHold = Completer<Result<String>>();
      final item = photoItem();
      await arrive(t, h, item);
      expect(h.transfer.receives, hasLength(1));
      expect(card, findsOneWidget);
      expect(picture, findsNothing);
      expect(fileRow, findsNothing);
      expect(arrow, findsNothing);
      await t.tap(card, warnIfMissed: false);
      await h.go(t);
      expect(
        find.byType(InteractiveViewer),
        findsNothing,
        reason: 'nothing opens while it loads',
      );
      expect(
        ModalRoute.of(t.element(card))!.isCurrent,
        isTrue,
        reason: 'no page or sheet lies over the conversation',
      );
      expect(h.transfer.receives, hasLength(1));
      final before = t.getSize(card);
      h.transfer.receiveHold!.complete(Ok(await realPng(t, h)));
      await h.go(t, 40);
      expect(picture, findsOneWidget);
      expect(t.getSize(card).height, closeTo(before.height, 1));
      final s = t.getSize(picture);
      expect(s.width / s.height, closeTo(2, 0.05));
      await h.close(t);
    },
  );

  testWidgets('loaded: the picture with its caption', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    h.transfer.receiveResult = Ok(await realPng(t, h));
    final item = photoItem();
    await arrive(t, h, item);
    await h.go(t, 40);
    expect(picture, findsOneWidget);
    expect(fileRow, findsNothing);
    expect(
      find.descendant(of: card, matching: find.text('Sea')),
      findsOneWidget,
    );
    await h.close(t);
  });

  testWidgets(
    'a failed fetch keeps the card with the arrow; a tap fetches again',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      h.transfer.receiveResult = const Err(NetworkFailure('x'));
      final item = photoItem();
      await arrive(t, h, item);
      expect(arrow, findsOneWidget);
      expect(fileRow, findsNothing);
      expect(picture, findsNothing);
      expect(
        find.descendant(of: card, matching: find.text('Sea')),
        findsOneWidget,
      );
      h.transfer.receiveResult = Ok(await realPng(t, h));
      await t.tap(arrow);
      await h.go(t, 40);
      expect(h.transfer.receives, hasLength(2));
      expect(picture, findsOneWidget);
      expect(arrow, findsNothing);
      await h.close(t);
    },
  );

  testWidgets('a tap opens the picture big', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    h.transfer.receiveResult = Ok(await realPng(t, h));
    final item = photoItem();
    await arrive(t, h, item);
    await h.go(t, 40);
    await t.tap(picture);
    await h.go(t, 40);
    expect(find.byType(InteractiveViewer), findsWidgets);
    await h.close(t);
  });

  for (final name in ['x.pdf', 'x.txt']) {
    testWidgets('a photo named $name is still a picture', (
      WidgetTester t,
    ) async {
      final h = TalkPickerHost();
      await h.open(t);
      final item = photoItem(name: name);
      h.transfer.receiveResult = Ok(await realPng(t, h, name: name));
      await arrive(t, h, item);
      await h.go(t, 40);
      expect(picture, findsOneWidget);
      expect(fileRow, findsNothing);
      await h.close(t);
    });
  }

  testWidgets('bytes that are not a picture: a file card', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    final bad = File('${h.root.path}/bad.png')
      ..writeAsStringSync('not a picture');
    h.transfer.receiveResult = Ok(bad.path);
    final item = photoItem();
    await arrive(t, h, item);
    await h.go(t, 40);
    expect(t.takeException(), isNull);
    expect(picture, findsNothing);
    expect(fileRow, findsOneWidget);
    await h.close(t);
  });

  testWidgets('no width and height: a file row', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    final item = photoItem(w: null, h: null);
    h.transfer.receiveResult = Ok(await realPng(t, h));
    await arrive(t, h, item);
    await h.go(t, 40);
    expect(fileRow, findsOneWidget);
    expect(picture, findsNothing);
    await h.close(t);
  });

  testWidgets('a PDF is a file row', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    final item = photoItem(
      name: 'Plan.pdf',
      mime: 'application/pdf',
      media: 'file',
      w: null,
      h: null,
    );
    final f = File('${h.root.path}/Plan.pdf')..writeAsStringSync('%PDF');
    h.transfer.receiveResult = Ok(f.path);
    await arrive(t, h, item);
    await h.go(t, 40);
    expect(fileRow, findsOneWidget);
    expect(picture, findsNothing);
    await h.close(t);
  });

  testWidgets('an expired photo is a file row and is not fetched', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    final item = photoItem(exp: testNowSeconds - 1);
    await arrive(t, h, item);
    expect(h.transfer.receives, isEmpty);
    expect(find.byKey(const ValueKey('admin-file-f1')), findsOneWidget);
    expect(picture, findsNothing);
    await h.close(t);
  });

  testWidgets(
    'a loaded photo whose file is deleted: a file card after a restart',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      h.transfer.receiveResult = Ok(await realPng(t, h));
      final item = photoItem();
      await arrive(t, h, item);
      await h.go(t, 40);
      expect(picture, findsOneWidget);
      // delete the file
      for (final f in h.root.listSync(recursive: true).whereType<File>()) {
        f.deleteSync();
      }
      final again = await restart(t, h);
      await again.go(t, 40);
      expect(t.takeException(), isNull);
      expect(picture, findsNothing);
      expect(fileRow, findsOneWidget);
      await again.close(t);
    },
  );
}

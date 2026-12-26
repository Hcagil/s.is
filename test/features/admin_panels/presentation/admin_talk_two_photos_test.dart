import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/core/failure.dart';

import '../../../support/crop_fakes.dart' show png;
import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_list_host.dart';
import '../../../support/talk_place_more.dart';
import '../../../support/talk_place_rig.dart';
import '../../../support/attach_flow.dart' show tick;
import '../application/admin_file_fakes.dart' show testNowSeconds, testPointer;

AdminItem computerPhoto() => AdminItem(
  id: 'p1',
  kind: 'file',
  seq: 40,
  removed: false,
  fields: {
    ...testPointer(name: 'shot.png', mime: 'image/png', conv: 'c1').toJson(),
    'kind': 'file',
    'v': 1,
    'media': 'image',
    'w': 540,
    'h': 1200,
    'caption': 'A picture',
  },
);

List<AdminItem> old() => [
  for (var i = 1; i <= 8; i++) saysLine('o$i', testNowSeconds - 100 + i),
];

void main() {
  setUpAll(loadAppFont);
  for (final place in [overMock, inTalk]) {
    for (final up in [500.0, 900.0]) {
      testWidgets(
        '$place: two photos sent in one go, reading higher up while they upload, the line I read stays ($up)',
        (WidgetTester t) async {
          final rig = TalkPlaceRig(
            place,
            host: MockListHost(photoIds: const ['p0', 'p1']),
          );
          await rig.open(t, old());
          final bytes = (await t.runAsync(() => png(540, 1200)))!;
          for (final id in ['p0', 'p1']) {
            rig.h.gallery.loadResults[id] = PickedImage(
              bytes: bytes,
              contentType: 'image/png',
              extension: 'png',
              preview: bytes,
            );
          }
          rig.h.transfer.hold = true;
          await rig.h.clip(t, 'attach-photo');
          await tick(t, ['p0', 'p1']);
          await rig.h.tap(t, 'sheet-send');
          await rig.h.go(t, 40);
          expect(
            rig.h.transfer.asks.length,
            1,
            reason: 'setup: the first is uploading',
          );
          await DragLog(rig, null).drag(t, up);
          final before = rig.reading(t);
          expect(before, isNotEmpty);
          rig.h.transfer.finish(0);
          await rig.h.go(t, 40);
          expect(
            rig.h.transfer.asks.length,
            2,
            reason: 'setup: the second is uploading',
          );
          same(before, t, rig);
          rig.h.transfer.finish(1);
          await rig.h.go(t, 40);
          expect(rig.h.fileMessages.length, 2, reason: 'setup: both were sent');
          same(before, t, rig);
          await rig.h.close(t);
        },
      );
    }

    testWidgets(
      '$place, reading higher up: a photo from the computer arrives above the line I read and loads late, the line stays',
      (WidgetTester t) async {
        final rig = TalkPlaceRig(place);
        await rig.open(t, [
          for (var i = 1; i <= 8; i++)
            saysLine('o$i', testNowSeconds - 1000 + i * 100),
        ]);
        await DragLog(rig, null).drag(t, 500);
        final before = rig.reading(t);
        expect(before, isNotEmpty);
        rig.clock(testNowSeconds - 650);
        rig.h.transfer.receiveHold = Completer<Result<String>>();
        await rig.arrive(t, [], files: [computerPhoto()]);
        expect(
          rig.h.transfer.receives,
          isNotEmpty,
          reason: 'setup: the photo is being fetched',
        );
        same(before, t, rig);
        final file = File('${rig.h.root.path}/in.png')
          ..writeAsBytesSync((await t.runAsync(() => png(540, 1200)))!);
        rig.h.transfer.receiveHold!.complete(Ok(file.path));
        await rig.h.go(t, 40);
        same(before, t, rig);
        expect(before.keys, isNot(contains('admin-msg-o1')));
        await DragLog(rig, null).drag(t, 1500);
        final photo = rig.rectOf(t, 'admin-file-bubble-p1');
        final o3 = rig.rectOf(t, 'admin-msg-o3');
        expect(photo, isNotNull);
        expect(o3, isNotNull);
        expect(
          photo!.top,
          greaterThanOrEqualTo(o3!.bottom - 1),
          reason:
              'the photo sits just below o3, above every line that was read',
        );
        expect(before.keys, isNot(contains('admin-msg-o3')));
        await rig.h.close(t);
      },
    );
  }
}

void same(Map<String, double> before, WidgetTester t, TalkPlaceRig rig) {
  final moved = movedBy(before, rig.tops(t));
  expect(
    moved.values.every((d) => d.abs() <= 1),
    isTrue,
    reason: 'px moved: $moved',
  );
}

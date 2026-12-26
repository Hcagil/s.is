import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/crop_fakes.dart' show png;
import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/talk_place_more.dart';
import '../../../support/talk_place_rig.dart';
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
    testWidgets(
      '$place, reading higher up: a photo from the computer arrives and loads late, the line I read stays',
      (WidgetTester t) async {
        final rig = TalkPlaceRig(place);
        await rig.open(t, old());
        await DragLog(rig, null).drag(t, 300);
        final before = rig.reading(t);
        expect(before, isNotEmpty);
        rig.h.transfer.receiveHold = Completer<Result<String>>();
        await rig.arrive(t, [], files: [computerPhoto()]);
        expect(
          rig.h.transfer.receives,
          isNotEmpty,
          reason: 'setup: the photo is being fetched',
        );
        void same(String when) {
          final moved = movedBy(before, rig.tops(t));
          expect(
            moved.values.every((d) => d.abs() <= 1),
            isTrue,
            reason: '$when, px moved: $moved',
          );
        }

        same('arrived');
        final bytes = (await t.runAsync(() => png(540, 1200)))!;
        final file = File('${rig.h.root.path}/in.png')..writeAsBytesSync(bytes);
        rig.h.transfer.receiveHold!.complete(Ok(file.path));
        await rig.h.go(t, 40);
        same('loaded');
        await rig.h.close(t);
      },
    );

    for (final (how, send) in [
      (
        'from the photo grid',
        (WidgetTester t, TalkPlaceRig r) => r.sendPhoto(t, 540, 1200),
      ),
      (
        'chosen through File',
        (WidgetTester t, TalkPlaceRig r) => r.sendPhotoFile(t, 540, 1200),
      ),
    ]) {
      testWidgets(
        '$place, reading higher up: a photo of mine $how brings me to the bottom, all of it in view',
        (WidgetTester t) async {
          final rig = TalkPlaceRig(place);
          await rig.open(t, old());
          await DragLog(rig, null).drag(t, 900);
          final key = await send(t, rig);
          await rig.h.go(t, 40);
          final row = rig.rectOf(t, key);
          expect(row, isNotNull);
          expect(
            row!.bottom,
            inInclusiveRange(rig.view(t).bottom - 60, rig.view(t).bottom + 1),
            reason: 'the photo ends just above the message box',
          );
          await rig.h.close(t);
        },
      );
    }
  }
}

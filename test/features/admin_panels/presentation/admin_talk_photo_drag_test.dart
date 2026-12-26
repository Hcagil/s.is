import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/talk_place_more.dart';
import '../../../support/talk_place_rig.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

/// Two old messages, three rows of mine with a long answer after each, three more answers; opened again.
Future<List<String>> chat(
  WidgetTester t,
  TalkPlaceRig rig,
  Future<String> Function(int n) mine,
) async {
  await rig.open(t, [
    for (var i = 1; i <= 2; i++) saysLine('o$i', testNowSeconds - 100 + i),
  ]);
  final keys = <String>[];
  for (var n = 0; n < 3; n++) {
    rig.clock(testNowSeconds + 20 * n);
    keys.add(await mine(n));
    await rig.arrive(t, [saysLine('a$n', testNowSeconds + 20 * n + 5)]);
  }
  await rig.arrive(t, [
    for (var i = 0; i < 3; i++) saysLine('b$i', testNowSeconds + 100 + i),
  ]);
  await rig.reopen(t);
  return keys;
}

/// Reads up to my first row and down again, twice, a little back and forth on the way; never to an end of the list, where the page itself stretches.
Future<DragLog> readUpAndDown(
  WidgetTester t,
  TalkPlaceRig rig,
  String first,
) async {
  final log = DragLog(rig, first);
  bool seen(String key) {
    final r = rig.rectOf(t, key);
    final v = rig.view(t);
    return r != null && r.bottom > v.top + 60 && r.top < v.bottom - 60;
  }

  for (var i = 0; i < 2; i++) {
    await log.drag(t, 9000, until: () => seen(first));
    expect(seen(first), isTrue, reason: 'setup: my first row was reached');
    for (var d = 0; d < 30 && !seen('admin-msg-b1'); d++) {
      await log.drag(t, -240, until: () => seen('admin-msg-b1'));
      if (!seen('admin-msg-b1')) await log.drag(t, 80);
    }
    expect(
      seen('admin-msg-b1'),
      isTrue,
      reason: 'setup: the later messages were reached',
    );
  }
  return log;
}

void main() {
  setUpAll(loadAppFont);
  for (final place in [overMock, inTalk]) {
    for (final (shape, w, h) in [
      ('tall', 540, 1200),
      ('wide', 1200, 540),
      ('square', 600, 600),
    ]) {
      testWidgets(
        '$place: dragging past $shape photos chosen through File moves the messages with the finger',
        (WidgetTester t) async {
          final rig = TalkPlaceRig(place);
          final keys = await chat(
            t,
            rig,
            (n) => rig.sendPhotoFile(t, w, h + n),
          );
          final log = await readUpAndDown(t, rig, keys.first);
          await rig.h.close(t);
          expect(log.jumps, isEmpty, reason: log.report);
        },
      );
    }

    for (final (shape, w, h) in [
      ('tall', 540, 1200),
      ('wide', 1200, 540),
      ('square', 600, 600),
    ]) {
      testWidgets(
        '$place: dragging past $shape photos from the photo grid moves the messages with the finger',
        (WidgetTester t) async {
          final rig = TalkPlaceRig(place);
          final keys = await chat(t, rig, (n) => rig.sendPhoto(t, w, h + n));
          final log = await readUpAndDown(t, rig, keys.first);
          await rig.h.close(t);
          expect(log.jumps, isEmpty, reason: log.report);
        },
      );
    }

    testWidgets(
      '$place: dragging past long texts of mine moves the messages with the finger',
      (WidgetTester t) async {
        final rig = TalkPlaceRig(place);
        final keys = await chat(t, rig, (n) async {
          await rig.arrive(t, [
            saysLine('own$n', testNowSeconds + 20 * n, from: 'owner'),
          ]);
          return 'admin-msg-own$n';
        });
        final log = await readUpAndDown(t, rig, keys.first);
        await rig.h.close(t);
        expect(log.jumps, isEmpty, reason: log.report);
      },
    );
  }
}

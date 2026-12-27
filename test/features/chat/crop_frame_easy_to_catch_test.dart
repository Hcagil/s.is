// The frame of the free crop screen is easy to catch, written from its
// contract: a touch target is at least 48 x 48 dp, so a drag that starts up to
// 24 dp from a corner or a side takes hold of it, inside and outside the
// frame, wherever the screen has room. A corner wins over the sides next to
// it. A small frame still moves when it is dragged from its middle.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../support/crop_grip_rig.dart';

const corners = [
  Hold.topLeft,
  Hold.topRight,
  Hold.bottomLeft,
  Hold.bottomRight,
];
const sides = [Hold.left, Hold.top, Hold.right, Hold.bottom];

/// Just under 24 dp away, all the way round.
const around = [
  Offset(-23, 0),
  Offset(23, 0),
  Offset(0, -23),
  Offset(0, 23),
  Offset(-16, -16),
  Offset(16, -16),
  Offset(-16, 16),
  Offset(16, 16),
];

/// Where [h] is on the frame [f], and the way into the frame from there.
(Offset, Offset) spotOf(Hold h, Rect f) => switch (h) {
  Hold.topLeft => (f.topLeft, const Offset(1, 1)),
  Hold.topRight => (f.topRight, const Offset(-1, 1)),
  Hold.bottomLeft => (f.bottomLeft, const Offset(1, -1)),
  Hold.bottomRight => (f.bottomRight, const Offset(-1, -1)),
  Hold.left => (f.centerLeft, const Offset(1, 0)),
  Hold.top => (f.topCenter, const Offset(0, 1)),
  Hold.right => (f.centerRight, const Offset(-1, 0)),
  Hold.bottom => (f.bottomCenter, const Offset(0, -1)),
  _ => throw ArgumentError('$h has no place on the frame'),
};

/// The nearest point to [p] on the part of the screen above the buttons.
Offset onScreen(WidgetTester t, Offset p) => Offset(
  p.dx.clamp(3, screenRect(t).right - 3),
  p.dy.clamp(3, areaRect(t).bottom - 1),
);

/// Reset: the frame is the whole photo again.
Future<void> wholePhoto(WidgetTester t) async {
  await t.tap(
    find.byKey(const ValueKey('crop-free-reset')),
    warnIfMissed: false,
  );
  await t.pumpAndSettle();
  final off =
      (frameRect(t).topLeft - photoRect(t).topLeft).distance +
      (frameRect(t).bottomRight - photoRect(t).bottomRight).distance;
  expect(off, lessThan(2), reason: 'setup: the frame is the whole photo');
}

/// A frame of [side] x [side] in the middle of the photo.
Future<void> middleFrame(WidgetTester t, double side) async {
  await wholePhoto(t);
  final c = photoRect(t).center;
  await sizeTo(t, Rect.fromCenter(center: c, width: 200, height: 200));
  if (side < 200) {
    await sizeTo(t, Rect.fromCenter(center: c, width: side, height: side));
  }
}

/// Drags from every point of [from] round each of [wanted]; the drags that did
/// not take hold of it. [ready] puts the frame in place before each drag.
Future<List<String>> misses(
  WidgetTester t,
  List<Hold> wanted,
  Future<void> Function() ready, {
  List<Offset> from = around,
}) async {
  final missed = <String>[];
  for (final want in wanted) {
    for (final away in from) {
      await ready();
      final (spot, into) = spotOf(want, frameRect(t));
      final finger = onScreen(t, spot + away);
      final got = await holdAt(t, finger, into * 30);
      if (got != want) {
        missed.add('${want.name}, finger ${finger - spot} away: ${got.name}');
      }
    }
  }
  return missed;
}

void main() {
  late PickedImage square;
  late PickedImage wide;
  late PickedImage tall;
  setUpAll(() async {
    square = await gripPhoto(1000, 1000);
    wide = await gripPhoto(1200, 240);
    tall = await gripPhoto(240, 1200);
  });

  group('the frame as large as the photo', () {
    for (final want in [...corners, ...sides]) {
      testWidgets('${want.name}: caught from every side', (t) async {
        await openGrip(t, square);
        expect(await misses(t, [want], () => wholePhoto(t)), isEmpty);
      });
    }

    testWidgets('small letters: every corner is caught', (t) async {
      await openGrip(t, square, letters: 0.85);
      expect(await misses(t, corners, () => wholePhoto(t)), isEmpty);
    });

    testWidgets('a very wide photo: every corner is caught', (t) async {
      await openGrip(t, wide);
      expect(await misses(t, corners, () => wholePhoto(t)), isEmpty);
    });

    testWidgets('a very tall photo: every corner is caught', (t) async {
      await openGrip(t, tall);
      expect(await misses(t, corners, () => wholePhoto(t)), isEmpty);
    });
  });

  group('a frame in the middle of the photo', () {
    testWidgets('every corner is caught, before the sides next to it', (
      t,
    ) async {
      await openGrip(t, square);
      expect(await misses(t, corners, () => middleFrame(t, 200)), isEmpty);
    });

    testWidgets('every side is caught', (t) async {
      await openGrip(t, square);
      expect(await misses(t, sides, () => middleFrame(t, 200)), isEmpty);
    });

    testWidgets('a drag far outside changes nothing', (t) async {
      await openGrip(t, square);
      await middleFrame(t, 200);
      final f = frameRect(t);
      for (final corner in corners) {
        final (spot, into) = spotOf(corner, f);
        expect(await holdAt(t, spot - into * 45, into * 30), Hold.nothing);
      }
    });
  });

  group('a small frame', () {
    for (final side in [72.0, 48.0, 34.0]) {
      testWidgets('$side dp: dragged from its middle it moves', (t) async {
        await openGrip(t, square);
        await middleFrame(t, side);
        final f = frameRect(t);
        expect(await holdAt(t, f.center, const Offset(25, 25)), Hold.whole);
        expect(frameRect(t).width, closeTo(f.width, 1));
        expect(frameRect(t).height, closeTo(f.height, 1));
      });
    }

    testWidgets('48 dp: every corner is caught from outside', (t) async {
      await openGrip(t, square);
      final missed = <String>[];
      for (final want in corners) {
        await middleFrame(t, 48);
        final (_, into) = spotOf(want, frameRect(t));
        missed.addAll(
          await misses(
            t,
            [want],
            () => middleFrame(t, 48),
            from: [
              Offset(-23 * into.dx, 0),
              Offset(0, -23 * into.dy),
              into * -16,
            ],
          ),
        );
      }
      expect(missed, isEmpty);
    });
  });
}

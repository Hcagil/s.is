import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/presentation/crop_frame.dart';

void main() {
  test('exactly 6 rects for a 300x400 frame', () {
    final frame = Rect.fromLTWH(100, 100, 300, 400);
    final areas = backSwipeAreas(frame);
    expect(areas.length, 6);

    final innerX = min(24, frame.width / 3);
    final innerY = min(24, frame.height / 3);
    const middleHeight = 104.0;

    expect(
      areas[0],
      Rect.fromLTRB(
        frame.left - 24,
        frame.top - 24,
        frame.left + innerX,
        frame.top + innerY,
      ),
    );
    expect(
      areas[1],
      Rect.fromLTRB(
        frame.left - 24,
        frame.bottom - innerY,
        frame.left + innerX,
        frame.bottom + 24,
      ),
    );
    expect(
      areas[2],
      Rect.fromLTRB(
        frame.left - 24,
        frame.center.dy - middleHeight / 2,
        frame.left + innerX,
        frame.center.dy + middleHeight / 2,
      ),
    );

    expect(
      areas[3],
      Rect.fromLTRB(
        frame.right - innerX,
        frame.top - 24,
        frame.right + 24,
        frame.top + innerY,
      ),
    );
    expect(
      areas[4],
      Rect.fromLTRB(
        frame.right - innerX,
        frame.bottom - innerY,
        frame.right + 24,
        frame.bottom + 24,
      ),
    );
    expect(
      areas[5],
      Rect.fromLTRB(
        frame.right - innerX,
        frame.center.dy - middleHeight / 2,
        frame.right + 24,
        frame.center.dy + middleHeight / 2,
      ),
    );
  });

  test('height 152: middle touches corners', () {
    final frame = Rect.fromLTWH(0, 0, 300, 152);
    final areas = backSwipeAreas(frame);
    expect(areas[2].top, equals(areas[0].bottom));
    expect(areas[2].bottom, equals(areas[1].top));
  });

  test('height 153: middle has 0.5 gap', () {
    final frame = Rect.fromLTWH(0, 0, 300, 153);
    final areas = backSwipeAreas(frame);
    expect(areas[2].top - areas[0].bottom, closeTo(0.5, 1e-9));
    expect(areas[1].top - areas[2].bottom, closeTo(0.5, 1e-9));
  });

  test('small frames: middle height equals innerY', () {
    final smallFrames = [
      Rect.fromLTWH(0, 0, 72, 72),
      Rect.fromLTWH(0, 0, 32, 32),
    ];
    for (final frame in smallFrames) {
      final areas = backSwipeAreas(frame);
      final innerY = min(24, frame.height / 3);
      expect(areas[2].height, closeTo(innerY, 1e-9));
    }
  });

  test('sum of heights <= 200 for various heights', () {
    final heights = [32, 72, 152, 153, 200, 600, 2000];
    for (final h in heights) {
      final frame = Rect.fromLTWH(0, 0, 300, h.toDouble());
      final areas = backSwipeAreas(frame);
      final leftSum = areas[0].height + areas[1].height + areas[2].height;
      final rightSum = areas[3].height + areas[4].height + areas[5].height;
      expect(leftSum, lessThanOrEqualTo(200.0001));
      expect(rightSum, lessThanOrEqualTo(200.0001));
    }
  });
}

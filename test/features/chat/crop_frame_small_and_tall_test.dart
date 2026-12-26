import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../support/crop_grip_rig.dart';
import 'crop_frame_easy_to_catch_test.dart' show wholePhoto, middleFrame;

void main() {
  late PickedImage square;
  late PickedImage tall;

  setUpAll(() async {
    square = await gripPhoto(1000, 1000);
    tall = await gripPhoto(240, 1200);
  });

  group('crop frame small and tall', () {
    for (final side in [72.0, 66.0]) {
      testWidgets('$side dp frame: the inner reach is a third, at most 24', (
        t,
      ) async {
        await openGrip(t, square);
        for (final off in [-1.5, 1.5]) {
          for (final corner in [false, true]) {
            await middleFrame(t, side);
            final f = frameRect(t);
            expect(f.width, closeTo(side, 1.2));
            final reach = (f.width / 3).clamp(0, 24).toDouble();
            final d = reach + off;
            final finger = corner
                ? f.topLeft + Offset(d, d)
                : Offset(f.left + d, f.center.dy);
            final want = off < 0
                ? (corner ? Hold.topLeft : Hold.left)
                : Hold.whole;
            expect(
              await holdAt(t, finger, const Offset(20, 20)),
              want,
              reason: 'corner=$corner d=$d reach=$reach',
            );
          }
        }
      });
    }

    testWidgets(
      'very tall photo: the bottom corners are caught from 23 dp below',
      (t) async {
        await openGrip(t, tall);
        for (final want in [Hold.bottomLeft, Hold.bottomRight]) {
          for (final away in const [
            Offset(0, 23),
            Offset(-16, 16),
            Offset(16, 16),
          ]) {
            await wholePhoto(t); // FIRST reset
            final left = want == Hold.bottomLeft;
            final corner = left
                ? frameRect(t).bottomLeft
                : frameRect(t).bottomRight; // THEN read the corner
            final finger = corner + away;
            expect(finger.dy, greaterThan(photoRect(t).bottom + 15));
            expect(
              await holdAt(t, finger, Offset(left ? 30 : -30, -30)),
              want,
              reason: '$want from $away',
            );
          }
        }
      },
    );

    testWidgets('C: every button still takes a press at its top edge', (
      WidgetTester t,
    ) async {
      final keys = [
        'crop-free-rotate',
        'crop-free-reset',
        'crop-free-cancel',
        'crop-free-done',
        'crop-chip-0',
        'crop-chip-1',
        'crop-chip-2',
      ];
      await openGrip(t, tall);
      // reset is hidden until frame changes
      await dragFrom(
        t,
        frameRect(t).topLeft + const Offset(10, 10),
        const Offset(20, 60),
      );
      for (final k in keys) {
        final b = find.byKey(ValueKey(k));
        expect(b, findsOneWidget);
        final r = t.getRect(b);
        for (final p in [Offset(r.center.dx, r.top + 2), r.center]) {
          final hit = t.hitTestOnBinding(p);
          final target = t.renderObject(b);
          expect(
            hit.path.any((e) => e.target == target),
            isTrue,
            reason: '$k at $p, rect $r',
          );
        }
      }

      // real presses
      // crop-free-reset
      await t.tapAt(
        t
            .getRect(find.byKey(const ValueKey('crop-free-reset')))
            .center
            .translate(
              0,
              -t.getRect(find.byKey(const ValueKey('crop-free-reset'))).height /
                      2 +
                  2,
            ),
      );
      await t.pumpAndSettle();
      expect(frameRect(t).top, closeTo(photoRect(t).top, 2));
      expect(frameRect(t).left, closeTo(photoRect(t).left, 2));

      // crop-free-rotate
      final wBefore = photoRect(t).width;
      await t.tapAt(
        t
            .getRect(find.byKey(const ValueKey('crop-free-rotate')))
            .center
            .translate(
              0,
              -t
                          .getRect(
                            find.byKey(const ValueKey('crop-free-rotate')),
                          )
                          .height /
                      2 +
                  2,
            ),
      );
      await t.pumpAndSettle();
      expect(photoRect(t).width, greaterThan(wBefore));

      // crop-free-cancel
      await t.tapAt(
        t
            .getRect(find.byKey(const ValueKey('crop-free-cancel')))
            .center
            .translate(
              0,
              -t
                          .getRect(
                            find.byKey(const ValueKey('crop-free-cancel')),
                          )
                          .height /
                      2 +
                  2,
            ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('crop-free-frame')), findsNothing);

      // crop-free-done
      await openGrip(t, tall);
      await t.tapAt(
        t
            .getRect(find.byKey(const ValueKey('crop-free-done')))
            .center
            .translate(
              0,
              -t.getRect(find.byKey(const ValueKey('crop-free-done'))).height /
                      2 +
                  2,
            ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('That photo could not be used.'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    });
  });
}

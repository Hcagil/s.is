import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_reading.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

final places = [
  ('the first of 60', 60, 0),
  ('the last of 60', 60, 59),
  ('the only one', 1, 0),
];

final screens = [
  ('a phone', const Size(411, 891), 1.0, 300.0),
  ('letters twice as big at 320 wide', const Size(320, 640), 2.0, 250.0),
  ('a phone on its side', const Size(891, 411), 1.0, 180.0),
];

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  for (final (placeName, count, at) in places) {
    for (final (screenName, size, letters, keyboard) in screens) {
      linksScene(
        r,
        'the asking message is $placeName, on $screenName: it is in view and the keyboard covers nothing',
        semantics: false,
        (t) async {
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          addTearDown(t.view.resetViewInsets);
          final p = LinksReading(r);
          p.load(p.messages(count, at: at));
          await p.fromQuestion(
            t,
            size: size,
            onQuestion: () async {
              t.platformDispatcher.textScaleFactorTestValue = letters;
              await r.go(t);
            },
          );
          expect(t.takeException(), isNull);
          if (letters == 2.0) {
            // The message does not fit here: it starts right below the glass header.
            final head = t
                .getBottomLeft(
                  find
                      .ancestor(
                        of: byK('admin-talk-back'),
                        matching: find.byType(BackdropFilter),
                      )
                      .first,
                )
                .dy;
            final msg = t.getRect(byK('admin-msg-m$at'));
            expect(
              msg.height,
              greaterThan(p.boxTop(t) - head),
              reason: 'setup: the message does not fit',
            );
            expect(
              msg.top,
              closeTo(head, 1),
              reason: 'it starts right below the header',
            );
          } else {
            expect(
              p.wholly(t, 'm$at'),
              isTrue,
              reason: 'the asking message is in view',
            );
          }
          expect(lightOf(t, 'm$at'), greaterThan(0));
          final last = p.ids(t).last;
          final gap = p.boxTop(t) - p.topOf(t, last)!;
          final y = p.topOf(t, 'm$at')!;
          t.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await r.go(t);
          expect(t.takeException(), isNull);
          expect(
            t.getRect(byK('admin-talk-input')).bottom,
            lessThanOrEqualTo(size.height - keyboard),
            reason: 'the box is above the keyboard',
          );
          if (at == count - 1 && size.height > size.width) {
            // With the largest letters it can be higher than the free space.
            expect(p.ids(t).last, 'm$at');
            final bubble = byK('admin-msg-m$at');
            final texts = find.descendant(
              of: bubble,
              matching: find.byType(RichText),
            );
            if (letters == 2.0) {
              // The ruling: the text counts, not the bubble's edge.
              final bottoms = [
                for (var i = 0; i < texts.evaluate().length; i++)
                  t.getRect(texts.at(i)).bottom,
              ];
              expect(bottoms, isNotEmpty);
              expect(
                bottoms.reduce((a, b) => a > b ? a : b),
                lessThanOrEqualTo(p.boxTop(t)),
                reason:
                    'every line of text of the newest message is above the box',
              );
            } else {
              expect(
                t.getRect(bubble).bottom,
                lessThanOrEqualTo(p.boxTop(t)),
                reason: 'the newest message ends above the box',
              );
            }
          }
          t.view.viewInsets = FakeViewPadding.zero;
          await r.go(t);
          expect(t.takeException(), isNull);
          expect(p.ids(t).last, last);
          final slack = letters == 2.0 ? 12.0 : 0.5;
          expect(p.boxTop(t) - p.topOf(t, last)!, closeTo(gap, slack));
          expect(
            p.topOf(t, 'm$at'),
            closeTo(y, slack),
            reason: 'the same place after the keyboard',
          );
        },
      );
    }
  }

  linksScene(
    r,
    'the asking message is the first of 60: it sits at the top, nothing empty above it, also after a drag',
    semantics: false,
    (t) async {
      final p = LinksReading(r);
      p.load(p.messages(60, at: 0));
      await p.fromQuestion(t);
      final y = p.topOf(t, 'm0')!;
      // Only the day stands above it.
      expect(y - p.barBottom(t), inInclusiveRange(0, 100));
      await p.drag(t, 400);
      expect(p.topOf(t, 'm0'), closeTo(y, 0.5));
    },
  );

  linksScene(
    r,
    'a question that is the only message sits where it sits from the Talk list',
    semantics: false,
    (t) async {
      final p = LinksReading(r);
      p.load(p.messages(1, at: 0));
      await p.fromQuestion(t);
      final gap = p.boxTop(t) - p.topOf(t, 'm0')!;
      await r.back(t);
      await r.back(t);
      await r.talk(t, 'c1');
      expect(p.boxTop(t) - p.topOf(t, 'm0')!, closeTo(gap, 0.5));
    },
  );
}

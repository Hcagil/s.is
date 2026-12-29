import 'dart:math' as math;

import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart' show says;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/page_walk.dart' show loadAppFonts;
import 'admin_page_walk_test.dart' show data, rig, tab, key;

void listCases() {
  for (final page in ['Dashboard', 'Talk']) {
    rig.scene(
      '$page: the first row rests below the top bar, scrolls under it, and a drag on the bar does not scroll',
      (t) async {
        rig.load([...data(), for (var i = 2; i < 20; i++) rig.convItem('c$i')]);
        await rig.open(t, size: const Size(360, 420));
        await tab(t, page);

        final barBottom = t.getBottomLeft(find.byType(AppBar).last).dy;

        final scrollables = find.byWidgetPredicate(
          (w) =>
              w is Scrollable &&
              axisDirectionToAxis(w.axisDirection) == Axis.vertical,
        );
        final elements = scrollables.evaluate();
        int best = 0;
        double maxHeight = 0.0;
        for (var i = 0; i < elements.length; i++) {
          final rect = t.getRect(scrollables.at(i));
          if (rect.height > maxHeight) {
            maxHeight = rect.height;
            best = i;
          }
        }
        final body = scrollables.at(best);

        final texts = find.descendant(of: body, matching: find.byType(Text));

        double highest() {
          final count = texts.evaluate().length;
          double minDy = double.infinity;
          for (var i = 0; i < count; i++) {
            final dy = t.getTopLeft(texts.at(i)).dy;
            if (dy < minDy) minDy = dy;
          }
          return minDy;
        }

        expect(
          highest(),
          greaterThanOrEqualTo(barBottom - 0.5),
          reason: 'the first row is below the bar',
        );
        final rest = highest();

        await t.drag(body, const Offset(0, -150));
        await t.pumpAndSettle();
        expect(
          highest(),
          lessThan(barBottom),
          reason: 'setup: content runs under the glass',
        );

        await t.drag(body, const Offset(0, 600));
        await t.pumpAndSettle();
        expect(highest(), closeTo(rest, 1));

        await t.dragFrom(Offset(180, barBottom - 10), const Offset(0, -150));
        await t.pumpAndSettle();
        expect(
          highest(),
          closeTo(rest, 1),
          reason: 'a drag on the bar does not scroll',
        );
      },
    );
  }
}

AdminItem conv(Map<String, Object?> more) => AdminItem(
  id: 'c:c1',
  kind: 'talk',
  seq: 1,
  removed: false,
  fields: {
    'id': 'c1',
    'topic': 'Topic c1',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    ...more,
  },
);

void chatCases() {
  rig.scene(
    'at the oldest end the first message and the older-missing note are whole below the header',
    (t) async {
      rig.load([
        conv({'hist_at': 1, 'full': false}),
        for (var i = 0; i < 30; i++)
          says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
      ]);
      await rig.open(t, size: const Size(360, 640));
      await tab(t, 'Talk');
      await key(t, 'admin-conv-tile-c1');

      final head = t
          .getBottomLeft(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('admin-talk-back')),
                  matching: find.byType(BackdropFilter),
                )
                .first,
          )
          .dy;

      // Verify messages run under the header
      await t.drag(
        find.byKey(const ValueKey('admin-msg-m29')),
        const Offset(0, 200),
      );
      await t.pumpAndSettle();
      final tops = [
        for (var i = 0; i < 30; i++)
          if (find.byKey(ValueKey('admin-msg-m$i')).evaluate().isNotEmpty)
            t.getTopLeft(find.byKey(ValueKey('admin-msg-m$i'))).dy,
      ];
      expect(
        tops.reduce(math.min),
        lessThan(head),
        reason: 'setup: messages run under the header',
      );

      // Scroll to the oldest end
      for (var i = 0; i < 12; i++) {
        await t.dragFrom(const Offset(180, 320), const Offset(0, 500));
        await t.pumpAndSettle();
      }

      // Check oldest message position
      expect(
        t.getTopLeft(find.byKey(const ValueKey('admin-msg-m0'))).dy,
        greaterThanOrEqualTo(head - 0.5),
        reason: 'the oldest message is below the header',
      );

      // Check older-missing note
      final note = find.byKey(const ValueKey('admin-talk-older-missing'));
      expect(
        note.hitTestable(),
        findsOneWidget,
        reason: 'the note is readable',
      );
      final r = t.getRect(note);
      expect(r.top, greaterThanOrEqualTo(0));
      expect(
        r.bottom,
        lessThanOrEqualTo(
          t.getTopLeft(find.byKey(const ValueKey('admin-msg-m0'))).dy + 0.5,
        ),
        reason: 'the note does not cover the oldest message',
      );
    },
  );

  rig.scene(
    'while older messages load the note is readable and the first message is whole below the header',
    (t) async {
      rig.load([
        conv({}),
        for (var i = 0; i < 30; i++)
          says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
      ]);
      await rig.open(t, size: const Size(360, 640));
      await tab(t, 'Talk');
      await key(t, 'admin-conv-tile-c1');

      final head = t
          .getBottomLeft(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('admin-talk-back')),
                  matching: find.byType(BackdropFilter),
                )
                .first,
          )
          .dy;

      // Verify messages run under the header
      await t.drag(
        find.byKey(const ValueKey('admin-msg-m29')),
        const Offset(0, 200),
      );
      await t.pumpAndSettle();
      final tops = [
        for (var i = 0; i < 30; i++)
          if (find.byKey(ValueKey('admin-msg-m$i')).evaluate().isNotEmpty)
            t.getTopLeft(find.byKey(ValueKey('admin-msg-m$i'))).dy,
      ];
      expect(
        tops.reduce(math.min),
        lessThan(head),
        reason: 'setup: messages run under the header',
      );

      // Scroll to the oldest end
      for (var i = 0; i < 12; i++) {
        await t.dragFrom(const Offset(180, 320), const Offset(0, 500));
        await t.pumpAndSettle();
      }

      // Check oldest message position
      expect(
        t.getTopLeft(find.byKey(const ValueKey('admin-msg-m0'))).dy,
        greaterThanOrEqualTo(head - 0.5),
        reason: 'the oldest message is below the header',
      );

      // Check history-loading note
      final note = find.byKey(const ValueKey('admin-talk-history-loading'));
      expect(
        note.hitTestable(),
        findsOneWidget,
        reason: 'the loading note is readable',
      );
      final r = t.getRect(note);
      expect(r.top, greaterThanOrEqualTo(0));
      expect(
        r.bottom,
        lessThanOrEqualTo(
          t.getTopLeft(find.byKey(const ValueKey('admin-msg-m0'))).dy + 0.5,
        ),
        reason: 'the loading note does not cover the oldest message',
      );
    },
  );
}

void keyboardCases() {
  rig.scene(
    'a very short screen with the keyboard up: the writing box keeps the focus and is wholly visible',
    (t) async {
      rig.load([
        rig.convItem('c1'),
        for (var i = 0; i < 30; i++)
          says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
      ]);
      await rig.open(t, size: const Size(320, 480));
      await tab(t, 'Talk');
      await key(t, 'admin-conv-tile-c1');

      final box = find.byKey(const ValueKey('admin-talk-input'));
      await t.tap(box);
      await t.pumpAndSettle();

      bool focused() =>
          find
              .descendant(
                of: box,
                matching: find.byType(EditableText),
                matchRoot: true,
              )
              .evaluate()
              .isNotEmpty &&
          t
              .widget<EditableText>(
                find.descendant(
                  of: box,
                  matching: find.byType(EditableText),
                  matchRoot: true,
                ),
              )
              .focusNode
              .hasFocus;

      expect(focused(), isTrue, reason: 'setup: the box has the focus');

      addTearDown(t.view.resetViewInsets);
      t.view.viewInsets = const FakeViewPadding(bottom: 250);
      await t.pumpAndSettle();

      expect(t.takeException(), isNull);
      expect(focused(), isTrue, reason: 'the box keeps the focus');

      final r = t.getRect(box);
      expect(r.top, greaterThanOrEqualTo(0));
      expect(
        r.bottom,
        lessThanOrEqualTo(480 - 250),
        reason: 'wholly above the keyboard',
      );
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(320));
      expect(box.hitTestable(), findsOneWidget);

      t.testTextInput.enterText('typed');
      await t.pump();
      expect(
        find.text('typed'),
        findsOneWidget,
        reason: 'what he types arrives',
      );
    },
  );
}

void headerDragCases() {
  rig.scene('a drag that starts on the chat header does not scroll', (t) async {
    rig.load([
      rig.convItem('c1'),
      for (var i = 0; i < 30; i++)
        says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
    ]);
    await rig.open(t, size: const Size(360, 640));
    await tab(t, 'Talk');
    await key(t, 'admin-conv-tile-c1');

    final head = t
        .getBottomLeft(
          find
              .ancestor(
                of: find.byKey(const ValueKey('admin-talk-back')),
                matching: find.byType(BackdropFilter),
              )
              .first,
        )
        .dy;
    final msg = find.byKey(const ValueKey('admin-msg-m27'));
    final rest = t.getTopLeft(msg).dy;

    await t.dragFrom(Offset(180, head - 6), const Offset(0, 150));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(msg).dy,
      closeTo(rest, 0.5),
      reason: 'the header does not scroll the chat',
    );

    // Control: the same drag on the messages scrolls
    await t.dragFrom(Offset(180, head + 100), const Offset(0, 150));
    await t.pumpAndSettle();
    expect(
      t.getTopLeft(msg).dy,
      greaterThan(rest + 50),
      reason: 'setup: the same drag on the messages scrolls',
    );
  });
}

void main() {
  setUpAll(loadAppFonts);
  setUp(rig.setUp);
  listCases();
  chatCases();
  keyboardCases();
  headerDragCases();
}

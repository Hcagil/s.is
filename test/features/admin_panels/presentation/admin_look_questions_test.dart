import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart' show k;
import '../../../support/page_walk.dart' show loadAppFonts;
import 'admin_page_walk_states_test.dart' show inGroup;

void main() {
  setUpAll(loadAppFonts);
  final rig = QRig();
  setUp(rig.setUp);
  const size = Size(412, 900);

  Future<void> refusedUrgent(WidgetTester t) async {
    rig.load([
      rig.convItem('c1'),
      inGroup(rig.q('Q-1', topic: 'chat', sub: 's1', at: 3), 'urgent'),
      inGroup(rig.q('Q-2', topic: 'chat', sub: 's1', at: 2), 'job'),
    ]);
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    await rig.pick(t, 'b');
    await rig.tapBack(t);
    rig.repo.sendResult = const Err(DeniedFailure());
    await t.tap(k('admin-send-sub-chat|s1'));
    await t.pumpAndSettle();
    expect(
      find.text("You don't have permission to do that."),
      findsOneWidget,
      reason: 'setup: refused',
    );
  }

  rig.scene('look 20: Talk about this has a small picture beside it', (
    t,
  ) async {
    rig.load([rig.q('Q-M-00012', at: 2)]);
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-M-00012');
    final button = k('admin-question-talk-Q-M-00012');
    final word = find.descendant(
      of: button,
      matching: find.text('Talk about this'),
    );
    final icon = find.descendant(of: button, matching: find.byType(Icon));
    expect(word, findsOneWidget);
    expect(icon, findsOneWidget);
    expect(t.getRect(icon).right, lessThanOrEqualTo(t.getRect(word).left));
    final iconCenterDy = t.getRect(icon).center.dy;
    expect(iconCenterDy, greaterThanOrEqualTo(t.getRect(word).top));
    expect(iconCenterDy, lessThanOrEqualTo(t.getRect(word).bottom));
  });

  rig.scene(
    'look 29: a refused answer says Not sent once in the list, not also Not sent yet',
    (t) async {
      await refusedUrgent(t);
      expect(find.text('Not sent'), findsOneWidget);
      expect(find.text('Not sent yet'), findsNothing);
    },
  );

  rig.scene('look 32: the empty circles are easy to see', (t) async {
    rig.load([rig.q('Q-1', at: 2)]);
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    for (final key in [
      'admin-question-choice-Q-1-0',
      'admin-question-choice-Q-1-1',
      'admin-question-choice-Q-1-other',
    ]) {
      final decorations = <BoxDecoration>[];
      final boxes = find.descendant(
        of: k(key),
        matching: find.byType(DecoratedBox),
      );
      boxes.evaluate().forEach((e) {
        final widget = e.widget as DecoratedBox;
        if (widget.decoration is BoxDecoration) {
          decorations.add(widget.decoration as BoxDecoration);
        }
      });
      final circle = decorations.firstWhere(
        (d) => d.shape == BoxShape.circle,
        orElse: () => throw Exception('no circle'),
      );
      final card = decorations.firstWhere(
        (d) => d.shape == BoxShape.rectangle && d.color != null,
        orElse: () => throw Exception('no card'),
      );
      final ringColor = (circle.border! as Border).top.color;
      expect((circle.border! as Border).top.width, greaterThan(0));
      final luminanceRing = ringColor.computeLuminance();
      final luminanceCard = card.color!.computeLuminance();
      final contrast =
          (max(luminanceRing, luminanceCard) + 0.05) /
          (min(luminanceRing, luminanceCard) + 0.05);
      expect(contrast, greaterThanOrEqualTo(3), reason: key);
    }
  });

  rig.scene('look 36: the send sign on Urgent does not cover the word', (
    t,
  ) async {
    await refusedUrgent(t);
    final chip = k('admin-questions-filter-urgent');
    final mark = k('admin-draft-mark');
    expect(mark, findsOneWidget, reason: 'the send sign is there');
    final word = find.descendant(
      of: chip,
      matching: find.textContaining('Urgent'),
    );
    final p = t.renderObject<RenderParagraph>(
      find.descendant(of: word, matching: find.byType(RichText)),
    );
    final box = p
        .getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: p.text.toPlainText().length,
          ),
        )
        .single
        .toRect()
        .shift(p.localToGlobal(Offset.zero));
    expect(t.getRect(mark).overlaps(box), isFalse);
  });
}

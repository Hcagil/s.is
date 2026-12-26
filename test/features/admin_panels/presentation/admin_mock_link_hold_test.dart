import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_versions_rig.dart';
import '../../../support/shown_ids.dart';
import '../../../support/question_links_rig.dart';

Offset linkAt(WidgetTester t, String plain) {
  final word = shownId(plain);
  final rich = find.descendant(
    of: byK('admin-msg-m-2'),
    matching: find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains(word),
    ),
  );
  final p = t.renderObject<RenderParagraph>(rich);
  final i = p.text.toPlainText().indexOf(word);
  final box = p
      .getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + word.length),
      )
      .first;
  return p.localToGlobal(box.toRect().center);
}

Future<MockVersionsRig> open(WidgetTester t) async {
  final h = MockVersionsRig();
  await h.start(t, 16, 17, 46);
  h.at(16, 23, 17);
  final other = h.version(2);
  final f = other['fields']! as Map<String, Object?>;
  f['text'] = 'Mock-M-00006: Other';
  (f['file']! as Map<String, Object?>)['mock'] = 6;
  (f['file']! as Map<String, Object?>)['mockName'] = 'Other';
  final m = h.version(1);
  (m['fields']! as Map<String, Object?>)['text'] =
      'Mock-M-00005: Login screen\n\nDecide Q-M-00001 and see Mock-M-00006';
  await h.r.change(t, items: [h.r.q.q('Q-M-00001', conv: 'c1')]);
  await h.computer(t, [other]);
  await h.computer(t, [m]);
  return h;
}

void main() {
  for (final link in ['Q-M-00001', 'Mock-M-00006']) {
    testWidgets('holding $link in a mock message does nothing', (
      WidgetTester t,
    ) async {
      final h = await open(t);
      await t.longPressAt(linkAt(t, link));
      await h.r.go(t);
      expect(h.r.opened, isEmpty);
      expect(find.text('mock view'), findsNothing);
      expect(byK('admin-questions-back'), findsNothing);
      await h.close(t);
    });
  }

  testWidgets(
    'control: a short press on the question number opens the question',
    (WidgetTester t) async {
      final h = await open(t);
      await t.tapAt(linkAt(t, 'Q-M-00001'));
      await h.r.go(t);
      expect(byK('admin-questions-back'), findsOneWidget);
      expect(h.r.opened, isEmpty);
      await h.close(t);
    },
  );

  testWidgets(
    'control: a short press on the other mock number opens that mock',
    (WidgetTester t) async {
      final h = await open(t);
      await t.tapAt(linkAt(t, 'Mock-M-00006'));
      await h.r.go(t);
      expect(find.text('mock view'), findsOneWidget);
      await h.close(t);
    },
  );

  testWidgets('holding the words of a mock message does nothing', (
    WidgetTester t,
  ) async {
    final h = await open(t);
    await t.longPressAt(linkAt(t, 'Decide'));
    await h.r.go(t);
    expect(h.r.opened, isEmpty);
    await h.close(t);
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_versions_rig.dart';
import '../../../support/shown_ids.dart';
import '../../../support/question_links_rig.dart';

Future<void> press(WidgetTester t, String word, MockVersionsRig h) async {
  await t.tapOnText(
    find.textRange.ofSubstring(
      shownId(word),
      descendentOf: byK('admin-msg-m-2'),
    ),
  );
  await h.r.go(t);
}

void main() {
  testWidgets('pressing the name opens the mock', (WidgetTester t) async {
    final h = MockVersionsRig();
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.words(1, 17, 0), h.version(1)]);
    await press(t, 'Login screen', h);
    expect(h.r.opened, ['/tmp/in/a.zip']);
    expect(find.text('mock view'), findsOneWidget);
    await h.close(t);
  });

  testWidgets('pressing the other words of the message opens it', (
    WidgetTester t,
  ) async {
    final h = MockVersionsRig();
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.words(1, 17, 0), h.version(1)]);
    await press(t, 'Caption 1', h);
    expect(h.r.opened, ['/tmp/in/a.zip']);
    expect(find.text('mock view'), findsOneWidget);
    await h.close(t);
  });

  testWidgets('on a replaced mock the name opens the newest version', (
    WidgetTester t,
  ) async {
    final h = MockVersionsRig();
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.version(1)]);
    h.r.transfer.receiveResult = const Ok('/tmp/in/b.zip');
    h.at(16, 23, 17);
    await h.computer(t, [h.version(2)]);
    await t.tapOnText(
      find.textRange.ofSubstring(
        'Login screen',
        descendentOf: byK('admin-msg-m-2'),
      ),
    );
    await h.r.go(t);
    expect(h.r.opened, ['/tmp/in/b.zip']);
    await h.close(t);
  });

  testWidgets('while it is downloading the name opens nothing', (
    WidgetTester t,
  ) async {
    final h = MockVersionsRig();
    await h.start(t, 16, 17, 46);
    h.r.transfer.receiveHold = Completer<Result<String>>();
    await h.computer(t, [h.version(1)]);
    await press(t, 'Login screen', h);
    expect(h.r.opened, isEmpty);
    expect(find.text('mock view'), findsNothing);
    await h.close(t);
  });

  testWidgets(
    'a message without the name keeps its words and shows the card with a button',
    (WidgetTester t) async {
      final h = MockVersionsRig();
      await h.start(t, 16, 17, 46);
      final m = h.version(1);
      (m['fields']! as Map<String, Object?>)['text'] = 'Look at this one';
      await h.computer(t, [m]);
      expect(
        find.textContaining('Look at this one', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Login screen', findRichText: true),
        findsOneWidget,
      );
      await t.tap(find.text('Open mock'));
      await h.r.go(t);
      expect(h.r.opened, ['/tmp/in/a.zip']);
      await h.close(t);
    },
  );

  testWidgets(
    'a question number in the mock text opens the question, not the mock',
    (WidgetTester t) async {
      final h = MockVersionsRig();
      await h.start(t, 16, 17, 46);
      final m = h.version(1);
      final text = 'Mock-M-00005: Login screen\n\nDecide Q-M-00001';
      (m['fields']! as Map<String, Object?>)['text'] = text;
      await h.r.change(t, items: [h.r.q.q('Q-M-00001', conv: 'c1')]);
      await h.computer(t, [m]);
      await press(t, 'Q-M-00001', h);
      expect(byK('admin-questions-back'), findsOneWidget);
      expect(h.r.opened, isEmpty);
      await h.close(t);
    },
  );

  testWidgets('another mock number in the text opens that mock', (
    WidgetTester t,
  ) async {
    final h = MockVersionsRig();
    await h.start(t, 16, 17, 46);
    await h.computer(t, [h.version(1)]);
    h.r.transfer.receiveResult = const Ok('/tmp/in/b.zip');
    final other = h.version(2);
    final f = other['fields']! as Map<String, Object?>;
    f['text'] = 'Mock-M-00006: Other\n\nx';
    (f['file']! as Map<String, Object?>)['mock'] = 6;
    (f['file']! as Map<String, Object?>)['mockName'] = 'Other';
    h.at(16, 23, 17);
    await h.computer(t, [other]);
    final first = h.version(1);
    (first['fields']! as Map<String, Object?>)['text'] =
        'Mock-M-00005: Login screen\n\nSee Mock-M-00006';
    h.r.transfer.receiveResult = const Ok('/tmp/in/c.zip');
    await h.computer(t, [first]);
    await press(t, 'Mock-M-00006', h);
    expect(h.r.opened, ['/tmp/in/b.zip']);
    await h.close(t);
  });

  testWidgets(
    'long press on a mock message does what it does on another message',
    (WidgetTester t) async {
      final h = MockVersionsRig();
      await h.start(t, 16, 17, 46);
      await h.computer(t, [h.words(1, 17, 0), h.version(1)]);

      Set<String> texts() => find.byType(RichText).evaluate().map((e) {
        final widget = e.widget as RichText;
        return widget.text.toPlainText();
      }).toSet();

      final before = texts();
      await t.longPress(find.text('words 1'));
      await h.r.go(t);
      final plain = texts().difference(before);
      if (plain.isNotEmpty) {
        await t.binding.handlePopRoute();
        await h.r.go(t);
      }

      final before2 = texts();
      await t.longPress(find.textContaining('Caption 1', findRichText: true));
      await h.r.go(t);
      final mock = texts().difference(before2);
      expect(mock, plain);
      expect(h.r.opened, isEmpty);
      await h.close(t);
    },
  );
}

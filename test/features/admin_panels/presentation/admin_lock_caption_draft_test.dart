import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/attach_flow.dart' show previewCaption;
import '../../../support/talk_picker_host.dart';
import '../../../features/admin_panels/application/admin_fakes.dart';

Finder k(String key) => find.byKey(ValueKey(key));

Future<void> toConversation(WidgetTester t, TalkPickerHost h) async {
  if (k('admin-talk-back').evaluate().isEmpty) {
    await t.tap(k('admin-conv-tile-c1'));
    await h.go(t);
  }
  expect(
    k('admin-talk-back'),
    findsOneWidget,
    reason: 'setup: the conversation is open',
  );
}

void main() {
  // control: after a lock a typed draft is back in the box
  testWidgets('control: after a lock a typed draft is back in the box', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    await h.type(t, 'Look here');
    await t.pump(const Duration(seconds: 2));
    await h.go(t);
    h.repo.fetchQueue = [
      [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
    ];
    await h.away(t, const Duration(minutes: 2, seconds: 5));
    expect(h.unlocked, isFalse, reason: 'setup: locked');
    await h.back(t);
    await h.go(t, 40);
    await toConversation(t, h);
    expect(h.box(t), 'Look here');
    await h.close(t);
  });

  final cases = [
    (
      'an edited caption takes the place of the text',
      'Look here',
      'Better words',
      'Better words',
    ),
    ('an unchanged caption is there once', 'Look here', null, 'Look here'),
    ('an emptied caption leaves the text', 'Look here', '', 'Look here'),
    ('a caption without text before it', '', 'New words', 'New words'),
    ('3000 characters stay whole', 'a' * 3000, 'b' * 3000, 'b' * 3000),
  ];

  for (final (name, typed, caption, want) in cases) {
    testWidgets('after a lock: $name', (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      if (typed.isNotEmpty) {
        await h.type(t, typed);
      }
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-photo-p0');
      expect(previewCaption(t), typed, reason: 'setup');
      if (caption != null) {
        await t.enterText(k('preview-caption'), caption);
        await t.pump();
        expect(previewCaption(t), caption, reason: 'setup');
      }
      h.repo.fetchQueue = [
        [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
      ];
      await h.away(t, const Duration(minutes: 2, seconds: 5));
      expect(h.unlocked, isFalse, reason: 'setup: locked');
      await h.back(t);
      await h.go(t, 40);
      expect(h.unlocked, isTrue, reason: 'setup: unlocked again');
      expect(find.byKey(const ValueKey('preview-caption')), findsNothing);

      await toConversation(t, h);

      expect(h.box(t), want);
      expect(h.fileMessages, isEmpty);
      expect(h.transfer.asks, isEmpty);
      await h.close(t);
    });
  }

  testWidgets(
    'after a lock the caption is a draft of that conversation, kept over an app restart',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await h.type(t, 'Look here');
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-photo-p0');
      expect(previewCaption(t), 'Look here');
      await t.enterText(k('preview-caption'), 'Better words');
      await t.pump();
      expect(previewCaption(t), 'Better words');

      h.repo.fetchQueue = [
        [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
      ];
      await h.away(t, const Duration(minutes: 2, seconds: 5));
      expect(h.unlocked, isFalse, reason: 'setup: locked');
      await h.back(t);
      await h.go(t, 40);
      expect(h.unlocked, isTrue, reason: 'setup: unlocked again');
      expect(find.byKey(const ValueKey('preview-caption')), findsNothing);

      await toConversation(t, h);

      await t.pump(const Duration(seconds: 2));
      await h.go(t);
      expect(h.drafts.saved.values, contains('Better words'));
      expect(h.drafts.saved.values, isNot(contains('Look here')));
      expect(h.drafts.saved.keys.single, contains('c1'));
      await h.close(t);
    },
  );
}

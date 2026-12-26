import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/attach_flow.dart' show previewCaption;
import '../application/admin_fakes.dart';
import 'admin_talk_draft_read_lock_test.dart'
    show toConversation, typedDuringRead, unlock;
import '../../../support/talk_picker_host.dart' show TalkPickerHost;

Finder k(String key) => find.byKey(ValueKey(key));

Future<void> toList(WidgetTester t, TalkPickerHost h) async {
  if (k('admin-talk-back').evaluate().isNotEmpty) {
    await h.tap(t, 'admin-talk-back');
  }
  if (k('admin-conv-tile-c1').evaluate().isEmpty) {
    await t.tap(
      find.descendant(of: k('admin-bottom-bar'), matching: find.text('Talk')),
    );
    await h.go(t);
  }
  expect(k('admin-talk-back'), findsNothing, reason: 'setup: the list');
}

void main() {
  for (final ends in [
    'while the first lock is on',
    'after the first unlock',
    'during the second lock',
  ]) {
    testWidgets(
      'two plain locks, the first draft read ends $ends: the caption and the box text are both there',
      (WidgetTester t) async {
        final (h, store) = await typedDuringRead(t);
        await h.clip(t, 'attach-photo');
        await h.tap(t, 'sheet-photo-p0');
        expect(previewCaption(t), 'New words', reason: 'setup');
        await t.enterText(k('preview-caption'), 'Better words');
        await t.pump();

        // first lock
        h.repo.fetchQueue = [
          [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
        ];
        await h.away(t, const Duration(minutes: 2, seconds: 5));
        expect(h.unlocked, isFalse, reason: 'setup: locked');

        final before = store.loads;

        if (ends == 'while the first lock is on') {
          store.release();
          await h.go(t, 40);
        }

        await unlock(t, h);

        await toList(t, h);

        await h.type(t, 'Box words');
        if (ends != 'while the first lock is on') {
          expect(
            store.loads,
            greaterThan(before),
            reason: 'setup: another read has started',
          );
        }

        if (ends == 'after the first unlock') {
          store.release();
          await h.go(t, 40);
        }

        // second lock
        h.repo.fetchQueue = [
          [snapRow(10, 10, snapId: 's10', cursor: 20, items: h.items)],
        ];
        await h.away(t, const Duration(seconds: 1));
        expect(h.unlocked, isFalse, reason: 'setup: locked again');

        if (ends == 'during the second lock') store.release();
        await h.go(t, 40);
        await unlock(t, h);

        await toList(t, h);

        await h.go(t, 40);
        final list = h.box(t);
        await toConversation(t, h);
        await h.go(t, 40);
        final conversation = h.box(t);

        expect(
          {'box text': list, 'caption': conversation},
          {'box text': 'Box words', 'caption': 'Better words'},
        );
        expect(h.fileMessages, isEmpty);
        await h.close(t);
      },
    );
  }
}

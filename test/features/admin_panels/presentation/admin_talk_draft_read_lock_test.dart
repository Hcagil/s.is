import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../../../support/gated_draft_store.dart';
import '../../../support/talk_picker_host.dart';
import '../application/admin_fakes.dart';
import 'admin_pages_close_at_new_link_test.dart' show newLink;

const inputKey = ValueKey('admin-talk-input');

Future<void> toConversation(WidgetTester t, TalkPickerHost h) async {
  // The list has a box of its own; only an open conversation has the back button.
  final open = find.byKey(const ValueKey('admin-talk-back'));
  if (open.evaluate().isEmpty) {
    if (find.byKey(const ValueKey('admin-conv-tile-c1')).evaluate().isEmpty) {
      await t.tap(
        find.descendant(
          of: find.byKey(const ValueKey('admin-bottom-bar')),
          matching: find.text('Talk'),
        ),
      );
      await h.go(t);
    }
    await t.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await h.go(t);
  }
  expect(
    find.byKey(inputKey),
    findsOneWidget,
    reason: 'setup: the conversation is open',
  );
}

Future<void> lock(WidgetTester t, TalkPickerHost h) async {
  h.repo.fetchQueue = [
    [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
  ];
  await h.away(t, const Duration(seconds: 1));
  expect(h.unlocked, isFalse, reason: 'setup: locked');
}

Future<void> unlock(WidgetTester t, TalkPickerHost h) async {
  await h.back(t);
  await h.go(t, 40);
  expect(h.unlocked, isTrue, reason: 'setup: unlocked again');
}

Future<void> typeLetters(WidgetTester t, TalkPickerHost h, String text) async {
  for (var i = 1; i <= text.length; i++) {
    await h.type(t, text.substring(0, i));
  }
}

Future<(TalkPickerHost, GatedDraftStore)> typedDuringRead(
  WidgetTester t,
) async {
  final store = GatedDraftStore({'talk:new': 'other'})..hold();
  final h = TalkPickerHost(drafts: store);
  await h.open(t);
  expect(
    store.loads,
    greaterThan(0),
    reason: 'setup: the first read is on its way',
  );
  await h.type(t, 'New words');
  expect(store.saves, 0, reason: 'setup: nothing written yet');
  expect(h.box(t), 'New words', reason: 'setup');
  return (h, store);
}

void main() {
  group('a slow read that began before a wipe', () {
    testWidgets('the old text does not come back into the box', (
      WidgetTester t,
    ) async {
      final store = GatedDraftStore({'talk:c1': 'old words'})..hold();
      final h = TalkPickerHost(drafts: store);
      await h.open(t);
      expect(
        store.loads,
        greaterThan(0),
        reason: 'setup: the first read is on its way',
      );
      expect(h.box(t), '', reason: 'setup: box empty');
      await newLink(t, h);
      expect(store.clears, greaterThan(0), reason: 'setup: wiped');
      store.release();
      await h.go(t, 40);
      await toConversation(t, h);
      await h.go(t);
      expect(h.box(t), '', reason: 'box still empty');
      await t.pump(const Duration(seconds: 2));
      await h.go(t);
      expect(h.box(t), '', reason: 'box still empty');
      expect(store.saved.values, isNot(contains('old words')));
      await h.close(t);
      store.release();
    });

    testWidgets(
      'the conversation is open again before the read ends: the old text does not come back',
      (WidgetTester t) async {
        final store = GatedDraftStore({'talk:c1': 'old words'})..hold();
        final h = TalkPickerHost(drafts: store);
        await h.open(t);
        expect(
          store.loads,
          greaterThan(0),
          reason: 'setup: the first read is on its way',
        );
        expect(h.box(t), '', reason: 'setup: box empty');
        await newLink(t, h);
        expect(store.clears, greaterThan(0), reason: 'setup: wiped');
        await toConversation(t, h);
        store.release();
        await h.go(t, 40);
        expect(h.box(t), '', reason: 'box still empty');
        await t.pump(const Duration(seconds: 2));
        await h.go(t);
        expect(h.box(t), '', reason: 'box still empty');
        expect(store.saved.values, isNot(contains('old words')));
        await h.close(t);
      },
    );
  });

  group('text typed while the first read runs', () {
    testWidgets(
      'then a lock at once, the read ends while locked: the text is there',
      (WidgetTester t) async {
        final (h, store) = await typedDuringRead(t);
        await lock(t, h);
        store.release();
        await h.go(t, 40);
        await unlock(t, h);
        await toConversation(t, h);
        await h.go(t, 40);
        expect(h.box(t), 'New words');
        expect(store.saved['talk:new'], 'other');
        await h.close(t);
      },
    );

    testWidgets(
      'then a lock at once, the read ends after the unlock: the text is there',
      (WidgetTester t) async {
        final (h, store) = await typedDuringRead(t);
        await lock(t, h);
        await unlock(t, h);
        await toConversation(t, h);
        store.release();
        await h.go(t, 40);
        expect(h.box(t), 'New words');
        expect(store.saved['talk:new'], 'other');
        await h.close(t);
      },
    );

    testWidgets('then a new link: the text is gone', (WidgetTester t) async {
      final (h, store) = await typedDuringRead(t);
      await newLink(t, h);
      store.release();
      await h.go(t, 40);
      await toConversation(t, h);
      await h.go(t);
      expect(h.box(t), '');
      await t.pump(const Duration(seconds: 2));
      await h.go(t);
      expect(store.saved.values, isNot(contains('New words')));
      expect(store.saveLog.toString(), isNot(contains('New words')));
      await h.close(t);
    });

    testWidgets('then a sign-out: the text is gone from the store', (
      WidgetTester t,
    ) async {
      final (h, store) = await typedDuringRead(t);
      h.emit(const SignedOut());
      await h.go(t, 40);
      expect(store.clears, greaterThan(0), reason: 'setup');
      store.release();
      await h.go(t, 40);
      await t.pump(const Duration(seconds: 2));
      await h.go(t);
      expect(store.saved, isEmpty);
      expect(store.saveLog.toString(), isNot(contains('New words')));
      await h.close(t);
    });

    testWidgets(
      'then a lock and a sign-out while locked: the text is gone from the store',
      (WidgetTester t) async {
        final (h, store) = await typedDuringRead(t);
        await lock(t, h);
        h.emit(const SignedOut());
        await h.go(t, 40);
        expect(store.clears, greaterThan(0), reason: 'setup');
        store.release();
        await h.go(t, 40);
        await t.pump(const Duration(seconds: 2));
        await h.go(t);
        expect(store.saved, isEmpty);
        expect(store.saveLog.toString(), isNot(contains('New words')));
        await h.close(t);
      },
    );
  });

  group('typed and locked at once, without a pause', () {
    testWidgets('every letter is there after the unlock', (
      WidgetTester t,
    ) async {
      final store = GatedDraftStore();
      final h = TalkPickerHost(drafts: store);
      await h.open(t);
      await h.go(t);
      await typeLetters(t, h, 'Every letter stays');
      await lock(t, h);
      await h.go(t, 40);
      await unlock(t, h);
      await toConversation(t, h);
      await h.go(t, 40);
      expect(h.box(t), 'Every letter stays');
      await h.close(t);
    });

    testWidgets('every letter is there, also behind an older stored text', (
      WidgetTester t,
    ) async {
      final store = GatedDraftStore({'talk:c1': 'old words'});
      final h = TalkPickerHost(drafts: store);
      await h.open(t);
      await h.go(t);
      expect(h.box(t), 'old words', reason: 'setup: old text present');
      await typeLetters(t, h, 'Every letter stays');
      await lock(t, h);
      await h.go(t, 40);
      await unlock(t, h);
      await toConversation(t, h);
      await h.go(t, 40);
      expect(h.box(t), 'Every letter stays');
      await h.close(t);
    });
  });
}

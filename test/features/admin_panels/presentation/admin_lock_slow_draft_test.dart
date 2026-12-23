import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_drafts.dart';

import '../../../support/attach_flow.dart' show previewCaption;
import '../../../support/spy_admin_draft_store.dart';
import '../../../support/talk_picker_host.dart';
import '../application/admin_fakes.dart';

/// A phone store that writes only when the test lets it.
class SlowDraftStore extends SpyAdminDraftStore {
  Completer<void>? gate;

  /// How long the phone takes for every read and write.
  Duration each = Duration.zero;

  @override
  Future<Map<String, String>> load() async {
    await Future<void>.delayed(each);
    return super.load();
  }

  @override
  Future<void> save(Map<String, String> m) async {
    final g = gate;
    if (g != null) {
      await g.future;
    }
    await Future<void>.delayed(each);
    await super.save(m);
  }
}

Future<String?> draft(WidgetTester t, TalkPickerHost h) =>
    t.runAsync(() => h.container.read(adminDraftsProvider).read('talk:c1'));

/// Caption page with an edited caption, then a real lock while the store is slow.
Future<(TalkPickerHost, SlowDraftStore)> locked(WidgetTester t) async {
  final store = SlowDraftStore();
  final h = TalkPickerHost(drafts: store);
  await h.open(t);
  await h.type(t, 'Look here');
  await t.pump(const Duration(seconds: 2));
  await h.go(t);
  expect(
    await draft(t, h),
    'Look here',
    reason: 'setup: the draft is read under this key',
  );
  await h.clip(t, 'attach-photo');
  await h.tap(t, 'sheet-photo-p0');
  await t.enterText(
    find.byKey(const ValueKey('preview-caption')),
    'Better words',
  );
  await t.pump();
  expect(previewCaption(t), 'Better words', reason: 'setup');
  store.gate = Completer<void>();
  h.repo.fetchQueue = [
    [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
  ];
  await h.away(t, const Duration(minutes: 2, seconds: 5));
  expect(h.unlocked, isFalse, reason: 'setup: locked');
  return (h, store);
}

void letGo(SlowDraftStore s) {
  final g = s.gate!;
  s.gate = null;
  g.complete();
}

/// Opens the conversation again when the lock closed it.
Future<void> toConversation(WidgetTester t, TalkPickerHost h) async {
  final open = find.byKey(const ValueKey('admin-talk-back'));
  if (open.evaluate().isEmpty) {
    await t.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
    await h.go(t);
  }
  expect(open, findsOneWidget, reason: 'setup: the conversation is open');
}

void main() {
  for (final ms in [20, 300, 1000]) {
    testWidgets(
      'every read and write takes $ms ms: the caption typed just before the lock is in the box',
      (WidgetTester t) async {
        final store = SlowDraftStore()..each = Duration(milliseconds: ms);
        final h = TalkPickerHost(drafts: store);
        await h.open(t);
        await h.type(t, 'Look here');
        await h.clip(t, 'attach-photo');
        await h.tap(t, 'sheet-photo-p0');
        await t.enterText(
          find.byKey(const ValueKey('preview-caption')),
          'Better words',
        );
        await t.pump();
        h.repo.fetchQueue = [
          [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
        ];
        await h.away(t, const Duration(minutes: 2, seconds: 5));
        expect(h.unlocked, isFalse, reason: 'setup: locked');
        await h.go(t, 60);
        await h.back(t);
        await h.go(t, 60);
        await toConversation(t, h);
        await h.go(t, 60);
        expect(h.box(t), 'Better words');
        await h.close(t);
      },
    );
  }

  testWidgets(
    'slow store, written before the unlock: the caption is in the box',
    (WidgetTester t) async {
      final (h, store) = await locked(t);
      letGo(store);
      await h.go(t);
      await h.back(t);
      await h.go(t, 40);
      expect(h.unlocked, isTrue, reason: 'setup');
      await toConversation(t, h);
      expect(h.box(t), 'Better words');
      await h.close(t);
    },
  );

  testWidgets(
    'slow store, written after the unlock: the caption is in the box',
    (WidgetTester t) async {
      final (h, store) = await locked(t);
      await h.back(t);
      await h.go(t, 40);
      expect(h.unlocked, isTrue, reason: 'setup');
      await toConversation(t, h);
      letGo(store);
      await h.go(t, 40);
      expect(h.box(t), 'Better words');
      await t.pump(const Duration(seconds: 2));
      expect(store.saved.values, contains('Better words'));
      await h.go(t);
      await h.close(t);
    },
  );

  testWidgets('nothing of the caption is in memory while locked', (
    WidgetTester t,
  ) async {
    final (h, store) = await locked(t);
    letGo(store);
    await h.go(t);
    expect(store.saved['talk:c1'], 'Better words', reason: 'setup: written');
    store.saved = {'talk:c1': 'from the store'};
    expect(
      await draft(t, h),
      'from the store',
      reason: 'the caption is not kept in memory',
    );
    await h.back(t);
    await h.close(t);
  });
}

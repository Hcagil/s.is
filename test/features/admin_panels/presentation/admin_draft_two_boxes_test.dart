import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/attach_flow.dart' show previewCaption;
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../application/admin_fakes.dart';
import 'admin_talk_draft_read_lock_test.dart'
    show toConversation, typedDuringRead, unlock;

void main() {
  testWidgets(
    'a caption typed while the first draft read runs is there after a plain lock',
    (WidgetTester t) async {
      final (h, store) = await typedDuringRead(t);
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-photo-p0');
      expect(previewCaption(t), 'New words', reason: 'setup');
      await t.enterText(byK('preview-caption'), 'Better words');
      await t.pump();
      h.repo.fetchQueue = [
        [snapRow(9, 9, snapId: 's9', cursor: 19, items: h.items)],
      ];
      // With the photo sheet open the lock comes after two minutes.
      await h.away(t, const Duration(minutes: 2, seconds: 5));
      expect(h.unlocked, isFalse, reason: 'setup: locked');
      store.release();
      await h.go(t, 40);
      await unlock(t, h);
      await toConversation(t, h);
      await h.go(t, 40);
      expect(h.box(t), 'Better words');
      expect(h.fileMessages, isEmpty);
      await h.close(t);
    },
  );

  final r = LinksRig();
  setUp(r.setUp);

  const ask = 'Q-M-00001';
  final ways = <String, Future<void> Function(WidgetTester)>{
    'from a question': (t) async {
      await r.tapLink(t, ask, within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-question-conv-$ask');
    },
    'in the half sheet over a mock': (t) async {
      await r.tapLink(t, 'Mock-M-00005', within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-preview-chat');
    },
  };

  for (final MapEntry(key: name, value: above) in ways.entries) {
    linksScene(
      r,
      'words continued $name are in the box below after Back, and the next letter loses nothing',
      semantics: false,
      (t) async {
        r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
        r.load(
          [
            convOf('c1'),
            says('c1', 'm1', 'See $ask and Mock-M-00005'),
            r.q.q(ask, conv: 'c1'),
          ],
          files: [mockFile('f1', 5, '1' * 32, version: 1)],
        );
        await r.open(t, size: const Size(411, 1200));
        await r.talk(t, 'c1');
        await r.type(t, 'a few words');
        await t.pump(const Duration(seconds: 1));
        await above(t);
        expect(
          byK('admin-bottom-bar').hitTestable(),
          findsNothing,
          reason: 'setup: a page lies above',
        );
        expect(r.box(t), 'a few words', reason: 'setup: the same words');
        await r.type(t, 'a few words and more');
        await t.pump(const Duration(seconds: 1));
        for (
          var i = 0;
          i < 4 && byK('admin-bottom-bar').hitTestable().evaluate().isEmpty;
          i++
        ) {
          await r.back(t);
        }
        expect(
          byK('admin-bottom-bar').hitTestable(),
          findsOneWidget,
          reason: 'setup: back at the lower box',
        );
        final below = r.box(t);
        await r.type(t, '$below!');
        await t.pump(const Duration(seconds: 1));
        await r.go(t);
        expect(below, 'a few words and more');
        expect(
          r.q.spy.saved.values.join(),
          contains('a few words and more!'),
          reason: 'nothing is lost',
        );
      },
    );
  }
}

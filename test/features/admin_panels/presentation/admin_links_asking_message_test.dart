import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  /// Opens the question from the Questions tab, then its conversation c1.
  Future<void> fromQuestion(
    WidgetTester t,
    List<AdminItem> messages, {
    List<AdminItem> files = const [],
  }) async {
    r.load([
      convOf('c1', topic: 'Colours'),
      ...messages,
      r.q.q(id, conv: 'c1'),
    ], files: files);
    await r.open(t);
    await r.q.openRow(t, id);
    await r.tapKey(t, 'admin-question-conv-$id');
    expect(
      byK('admin-talk-input'),
      findsOneWidget,
      reason: 'setup: the conversation is open',
    );
  }

  /// The place named [key] is wholly on the screen, above the message box.
  void onScreen(WidgetTester t, String key) {
    final rect = t.getRect(byK(key));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(
      rect.bottom,
      lessThanOrEqualTo(t.getTopLeft(byK('admin-talk-input')).dy),
    );
  }

  /// [item] is lit now and dark again some seconds later.
  Future<void> lightsUpOnce(WidgetTester t, String item) async {
    expect(lightOf(t, item), greaterThan(0), reason: 'lit');
    await t.pump(const Duration(seconds: 3));
    await r.go(t, 20);
    expect(lightOf(t, item), 0, reason: 'the light is out');
    expect(byK('admin-talk-input'), findsOneWidget);
  }

  for (final (name, at) in [
    ('the oldest', 0),
    ('one in the middle', 50),
    ('the newest', 99),
  ]) {
    linksScene(
      r,
      'point 9: it opens at my question when that is $name of 100 messages',
      semantics: false,
      (t) async {
        await fromQuestion(t, [
          for (var i = 0; i < 100; i++)
            says(
              'c1',
              'm$i',
              i == at ? 'Please decide $id' : 'line $i',
              at: 1000 + i,
              seq: 2 + i,
            ),
        ]);
        onScreen(t, 'admin-msg-m$at');
        await lightsUpOnce(t, 'm$at');
      },
    );
  }

  linksScene(
    r,
    'point 9: asked only in the caption of a file: it opens at that file',
    semantics: false,
    (t) async {
      await fromQuestion(
        t,
        [
          for (var i = 0; i < 40; i++)
            says('c1', 'm$i', 'line $i', at: 1797510000 + i, seq: 2 + i),
        ],
        files: [docFile('f7', '7' * 32, caption: 'Plan for $id')],
      );
      onScreen(t, 'admin-file-bubble-f7');
      await lightsUpOnce(t, 'f7');
    },
  );

  linksScene(
    r,
    'point 9: my own message that names the number is not the asking one',
    semantics: false,
    (t) async {
      await fromQuestion(t, [
        for (var i = 0; i < 60; i++)
          if (i == 2)
            says(
              'c1',
              'm2',
              'Ask me about $id',
              from: 'owner',
              at: 1002,
              seq: 4,
            )
          else if (i == 5)
            says('c1', 'm5', 'Please decide $id', at: 1005, seq: 7)
          else if (i == 55)
            says(
              'c1',
              'm55',
              'I will answer $id',
              from: 'owner',
              at: 1055,
              seq: 57,
            )
          else
            says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
      ]);
      onScreen(t, 'admin-msg-m5');
      expect(byK('admin-anchor-m55'), findsNothing);
      expect(byK('admin-anchor-m2'), findsNothing);
      await lightsUpOnce(t, 'm5');
    },
  );

  linksScene(r, 'point 9: opened from the Talk list nothing lights up', (
    t,
  ) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Please decide $id'),
      r.q.q(id, conv: 'c1'),
    ]);
    await r.open(t);
    await r.talk(t, 'c1');
    expect(byK('admin-msg-m1'), findsOneWidget);
    expect(byK('admin-anchor-m1'), findsNothing);
  });

  linksScene(
    r,
    'point 9: the conversation opened from a question works with a screen reader',
    (t) async {
      await fromQuestion(t, [says('c1', 'm1', 'Please decide $id')]);
      expect(
        t.takeException(),
        isNull,
        reason: 'the tree for screen readers can be built',
      );
    },
  );
}

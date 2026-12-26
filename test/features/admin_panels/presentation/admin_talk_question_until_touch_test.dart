import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_reading.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

import 'package:sis/features/admin_panels/domain/admin_item.dart';

const id = 'Q-M-00001';

void main() {
  final r = LinksRig();
  setUp(r.setUp);
  final p = LinksReading(r);

  // Helper to create 40 messages
  List<AdminItem> buildMessages() {
    return List.generate(
      40,
      (i) => says('c1', 'm$i', 'line $i', at: 1000 + i, seq: 2 + i),
    );
  }

  // Scenarios
  final scenarios = [
    {
      'name': 'late asking message',
      'modify': (List<AdminItem> msgs) {
        // no change to msgs
      },
      'late': says('c1', 'late', 'Please decide $id', at: 1005, seq: 90),
    },
    {
      'name': 'older asking message',
      'modify': (List<AdminItem> msgs) {
        msgs[30] = says('c1', 'm30', 'Please decide $id', at: 1030, seq: 32);
      },
      'late': says('c1', 'late', 'First about $id', at: 1005, seq: 90),
    },
  ];

  for (final scenario in scenarios) {
    final messages = buildMessages();
    (scenario['modify']! as void Function(List<AdminItem>))(messages);
    final lateMsg = scenario['late'] as AdminItem;

    // Untouched
    linksScene(r, '${scenario['name']} - untouched', (t) async {
      r.load([
        convOf('c1', topic: 'Colours'),
        ...messages,
        r.q.q(id, conv: 'c1'),
      ]);
      await r.open(t);
      await r.q.openRow(t, id);
      await r.tapKey(t, 'admin-question-conv-$id');
      await r.change(t, items: [lateMsg]);
      await r.go(t, 20);
      expect(
        p.shown(t).map((e) => e.$1).contains('late'),
        isTrue,
        reason: 'late message should be visible',
      );
      expect(
        lightOf(t, 'late') > 0,
        isTrue,
        reason: 'late message should be lit',
      );
    });

    // After a scroll
    linksScene(r, '${scenario['name']} - after a scroll', (t) async {
      r.load([
        convOf('c1', topic: 'Colours'),
        ...messages,
        r.q.q(id, conv: 'c1'),
      ]);
      await r.open(t);
      await r.q.openRow(t, id);
      await r.tapKey(t, 'admin-question-conv-$id');
      await p.drag(t, 200);
      final before = p.shown(t);
      await r.change(t, items: [lateMsg]);
      await r.go(t, 20);
      expect(p.shown(t), equals(before));
    });

    // After a touch on the message box
    linksScene(r, '${scenario['name']} - after a touch on the message box', (
      t,
    ) async {
      r.load([
        convOf('c1', topic: 'Colours'),
        ...messages,
        r.q.q(id, conv: 'c1'),
      ]);
      await r.open(t);
      await r.q.openRow(t, id);
      await r.tapKey(t, 'admin-question-conv-$id');
      await r.tapKey(t, 'admin-talk-input');
      await r.go(t, 20);
      final before = p.shown(t);
      await r.change(t, items: [lateMsg]);
      await r.go(t, 20);
      expect(p.shown(t), equals(before));
    });

    // While writing
    linksScene(r, '${scenario['name']} - while writing', (t) async {
      r.load([
        convOf('c1', topic: 'Colours'),
        ...messages,
        r.q.q(id, conv: 'c1'),
      ]);
      await r.open(t);
      await r.q.openRow(t, id);
      await r.tapKey(t, 'admin-question-conv-$id');
      await r.tapKey(t, 'admin-talk-input');
      await t.enterText(byK('admin-talk-input'), 'half a sent');
      await r.go(t);
      final before = p.shown(t);
      await r.change(t, items: [lateMsg]);
      await r.go(t, 20);
      expect(find.text('half a sent'), findsOneWidget);
      expect(p.shown(t), equals(before));
    });
  }
}

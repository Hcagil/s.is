import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';
const line = 'admin-question-conv-$id';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  /// The page of the question, reached from a message of the conversation c2.
  Future<void> question(WidgetTester t, List<AdminItem> items) async {
    r.load([
      convOf('c2', topic: 'Notes'),
      says('c2', 'n1', 'See $id'),
      ...items,
    ]);
    await r.open(t);
    await r.talk(t, 'c2');
    await r.tapLink(t, id, within: 'admin-msg-n1');
    expect(
      byK('admin-questions-back'),
      findsOneWidget,
      reason: 'setup: the question is open',
    );
  }

  final kinds = <String, AdminItem Function(String? conv)>{
    'an open': (conv) => r.q.q(id, conv: conv),
    'a decided': (conv) => decided(id, conv: conv),
  };

  for (final MapEntry(key: kind, value: make) in kinds.entries) {
    linksScene(
      r,
      'point 8: $kind question names its conversation, not its number',
      (t) async {
        await question(t, [convOf('c1', topic: 'Colours'), make('c1')]);
        expect(
          find.descendant(
            of: byK(line),
            matching: find.text('Talk: Colours'),
            matchRoot: true,
          ),
          findsOneWidget,
        );
        expect(find.textContaining('From c'), findsNothing);
        expect(find.textContaining('c1'), findsNothing);
      },
    );
    linksScene(
      r,
      'points 8, 10: the Talk line of $kind question opens the conversation and Back returns, three times',
      semantics: false,
      (t) async {
        await question(t, [
          convOf('c1', topic: 'Colours'),
          says('c1', 'm1', 'Please decide $id'),
          make('c1'),
        ]);
        for (var i = 0; i < 3; i++) {
          await r.tapKey(t, line);
          expect(byK('admin-msg-m1'), findsOneWidget);
          expect(byK('admin-talk-input'), findsOneWidget);
          expect(byK('admin-questions-back'), findsNothing);
          await r.back(t);
          expect(byK('admin-questions-back'), findsOneWidget);
          expect(find.text('text $id'), findsOneWidget);
        }
        await r.back(t);
        expect(byK('admin-msg-n1'), findsOneWidget);
      },
    );
    linksScene(
      r,
      'point 11: the conversation of $kind question is gone: its line cannot be tapped',
      (t) async {
        await question(t, [make('c9')]);
        expect(byK(line), findsOneWidget);
        await t.tap(byK(line), warnIfMissed: false);
        await r.go(t);
        expect(byK('admin-questions-back'), findsOneWidget);
        expect(byK('admin-talk-input'), findsNothing);
        expect(r.q.repo.sent, isEmpty);
      },
    );
    linksScene(
      r,
      'point 11: the line of $kind question turns grey when its conversation goes',
      (t) async {
        Color? colour() =>
            spansOnScreen(t)
                .firstWhere((s) => s.text.startsWith('Talk: '))
                .style
                .color;
        await question(t, [convOf('c1', topic: 'Colours'), make('c1')]);
        final before = colour();
        await r.change(t, items: [gone('c:c1', 'talk')]);
        expect(colour(), isNot(before));
        await t.tap(byK(line), warnIfMissed: false);
        await r.go(t);
        expect(byK('admin-talk-input'), findsNothing);
      },
    );
    linksScene(
      r,
      'point 12: $kind question without a conversation has no Talk line',
      (t) async {
        await question(t, [make(null)]);
        expect(byK(line), findsNothing);
        expect(find.textContaining('Talk: '), findsNothing);
      },
    );
  }
}

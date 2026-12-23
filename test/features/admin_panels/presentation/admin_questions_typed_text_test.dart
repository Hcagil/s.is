import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(() {
    rig.entry = true;
    rig.useClock();
  });

  AdminItem q1({List<String> answers = const ['a', 'b'], int seq = 1}) =>
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3, answers: answers, seq: seq);
  AdminItem written(String id, {String? question, int seq = 1}) => rig.q(
    id,
    topic: 'chat',
    sub: 's$id',
    at: 1,
    seq: seq,
    question: question,
    kind: 'text',
    answers: const [],
  );
  AdminItem q9() => rig.q('Q-9', topic: 'chat', sub: 's9', at: 9);
  List<AdminItem> same() => [q1(), written('Q-3'), written('Q-4'), q9()];
  List<AdminItem> changed() => [
    q1(answers: const ['c', 'd'], seq: 2),
    written('Q-3', question: 'new words 3', seq: 2),
    written('Q-4'),
    q9(),
  ];

  Finder box(String id) => find.byKey(ValueKey('admin-question-text-$id'));
  String textOf(WidgetTester t, String id) =>
      t.widget<TextField>(box(id)).controller!.text;

  Future<void> openOther(WidgetTester t) async {
    await t.tap(find.textContaining('Other'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
  }

  Future<void> openTitle(WidgetTester t, String title) async {
    await t.tap(find.text(title));
    await t.pumpAndSettle();
  }

  Future<void> type(WidgetTester t, String id, String text) async {
    await t.enterText(box(id), text);
    await t.pump(const Duration(seconds: 1));
    await rig.tapBack(t);
  }

  /// Types into three questions and saves none of them.
  Future<void> typeAll(WidgetTester t) async {
    rig.load(same());
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    await openOther(t);
    await type(t, 'Q-1', 'half one');
    await rig.openRow(t, 'Q-3');
    await type(t, 'Q-3', 'half three');
    await rig.openRow(t, 'Q-4');
    await type(t, 'Q-4', 'half four');
  }

  void listIsBack() {
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: the list was read');
    expect(find.text('text Q-9'), findsOneWidget, reason: 'setup: list shown');
    expect(
      rig.repo.sent.where((m) => m.containsKey('answer')),
      isEmpty,
      reason: 'typed text is never sent by itself',
    );
  }

  Future<void> restart(WidgetTester t, List<AdminItem> list) async {
    rig.loadFresh(list);
    await rig.restart(t, size: size, killed: true);
    listIsBack();
  }

  bool open() => rig.container.read(adminPanelsProvider).hasSnapshot;

  final ways = <String, Future<void> Function(WidgetTester, List<AdminItem>)>{
    'the app was closed': restart,
    'the app was locked': (t, list) async {
      rig.toBackground(t);
      await t.pump(const Duration(seconds: 1));
      expect(open(), isFalse, reason: 'setup: locked');
      rig.loadFresh(list);
      rig.toForeground(t);
      await t.pumpAndSettle();
      expect(rig.unlock.calls, 2, reason: 'setup: unlocked again');
      await rig.tapTab(t, 'Questions');
      listIsBack();
    },
    'the list came while the unlock was waiting': (t, list) async {
      rig.toBackground(t);
      await t.pump(const Duration(seconds: 1));
      expect(open(), isFalse, reason: 'setup: locked');
      rig.loadFresh(list);
      final hold = Completer<AdminUnlockResult>();
      rig.unlock.hold = hold;
      rig.toForeground(t);
      // Not advance(): the spinner of the wait never settles.
      rig.now = rig.now.add(const Duration(seconds: 10));
      await t.pump();
      await t.pump(const Duration(seconds: 10));
      await t.pump(const Duration(milliseconds: 100));
      expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: read while locked');
      hold.complete(AdminUnlockResult.ok);
      rig.unlock.hold = null;
      await t.pumpAndSettle();
      await rig.tapTab(t, 'Questions');
      listIsBack();
    },
    'the panels were left': (t, list) async {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('admin-bottom-bar')),
        findsNothing,
        reason: 'setup: the panels are left',
      );
      rig.loadFresh(list);
      await rig.advance(t, const Duration(seconds: 10));
      expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: read from home');
      await t.tap(find.byKey(const ValueKey('base-open')));
      await t.pumpAndSettle();
      await rig.tapTab(t, 'Questions');
      listIsBack();
    },
  };

  for (final way in ways.keys) {
    rig.scene('$way: the question changed, its typed text is dropped', (
      tester,
    ) async {
      rig.entry = true;
      rig.useClock();
      await typeAll(tester);
      await ways[way]!(tester, changed());
      await openTitle(tester, 'new words 3');
      expect(
        textOf(tester, 'Q-3'),
        isEmpty,
        reason: 'the text belonged to the old question',
      );
    });

    rig.scene('$way: another question changed, this typed text stays', (
      tester,
    ) async {
      rig.entry = true;
      rig.useClock();
      await typeAll(tester);
      await ways[way]!(tester, changed());
      await openTitle(tester, 'text Q-4');
      expect(textOf(tester, 'Q-4'), 'half four');
    });

    rig.scene('$way: the options changed, the typed Other text is dropped', (
      tester,
    ) async {
      rig.entry = true;
      rig.useClock();
      await typeAll(tester);
      await ways[way]!(tester, changed());
      await rig.openRow(tester, 'Q-1');
      expect(find.text('c'), findsOneWidget, reason: 'setup: the new options');
      expect(find.text('half one'), findsNothing);
      if (box('Q-1').evaluate().isEmpty) await openOther(tester);
      expect(textOf(tester, 'Q-1'), isEmpty);
    });

    rig.scene('$way: nothing changed, every typed text stays', (tester) async {
      rig.entry = true;
      rig.useClock();
      await typeAll(tester);
      await ways[way]!(tester, same());
      await rig.openRow(tester, 'Q-3');
      expect(textOf(tester, 'Q-3'), 'half three');
      await rig.tapBack(tester);
      await rig.openRow(tester, 'Q-1');
      if (box('Q-1').evaluate().isEmpty) await openOther(tester);
      expect(textOf(tester, 'Q-1'), 'half one');
    });
  }

  rig.scene(
    'the question changed and changed back: the typed text does not return',
    (tester) async {
      await typeAll(tester);
      await restart(tester, changed());
      await tester.pump(const Duration(seconds: 1));
      await restart(tester, same());
      await rig.openRow(tester, 'Q-3');
      expect(textOf(tester, 'Q-3'), isEmpty);
    },
  );

  rig.scene('text stored by the released app is shown in the box', (
    tester,
  ) async {
    rig.setUp(drafts: {'q:Q-3': 'old words'});
    rig.load(same());
    await rig.open(tester, size: size);
    listIsBack();
    expect(
      find.byKey(const ValueKey('admin-question-saved-Q-3')),
      findsNothing,
      reason: 'never saved by the owner',
    );
    await rig.openRow(tester, 'Q-3');
    expect(textOf(tester, 'Q-3'), 'old words');
    expect(tester.takeException(), isNull);
  });

  rig.scene('text stored by the released app is shown under Other', (
    tester,
  ) async {
    rig.setUp(drafts: {'q:Q-1': 'old words'});
    rig.load(same());
    await rig.open(tester, size: size);
    listIsBack();
    await rig.openRow(tester, 'Q-1');
    expect(textOf(tester, 'Q-1'), 'old words');
    expect(tester.takeException(), isNull);
  });

  rig.scene('text stored by the released app stays after one more restart', (
    tester,
  ) async {
    rig.setUp(drafts: {'q:Q-3': 'old words'});
    rig.load(same());
    await rig.open(tester, size: size);
    await tester.pump(const Duration(seconds: 1));
    await restart(tester, same());
    await rig.openRow(tester, 'Q-3');
    expect(textOf(tester, 'Q-3'), 'old words');
  });

  rig.scene(
    'text stored by the released app belongs to the question it was first shown with',
    (tester) async {
      rig.setUp(drafts: {'q:Q-3': 'old words'});
      rig.load(same());
      await rig.open(tester, size: size);
      await tester.pump(const Duration(seconds: 1));
      await restart(tester, changed());
      await openTitle(tester, 'new words 3');
      expect(textOf(tester, 'Q-3'), isEmpty);
    },
  );

  rig.scene('damaged stored values do not stop the panels', (tester) async {
    rig.setUp(
      drafts: {
        'q:Q-1': '',
        'qc:Q-1': '[]',
        'qc:Q-3': '{broken',
        'qc:Q-4': '{"f": 5}',
        'q:': 'x',
        'talk:c1': 'hello',
      },
    );
    rig.load([...same(), rig.convItem('c1')]);
    await rig.open(tester, size: size);
    listIsBack();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(rig.spy.saved['talk:c1'], 'hello', reason: 'other drafts stay');
  });
}

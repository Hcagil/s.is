import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/gated_draft_store.dart';
import '../application/admin_fakes.dart';

/// Typed and sent while the first draft read still runs: sent once, and neither text comes back.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  late GatedDraftStore store;
  late AdminAnswerResult confirmation;

  List<AdminItem> items() => [
    rig.convItem('c1'),
    rig.q(
      'Q-3',
      topic: 'chat',
      sub: 's3',
      at: 2,
      kind: 'text',
      answers: const [],
    ),
    rig.q('Q-9', topic: 'chat', sub: 's9', at: 1),
  ];
  final talkBox = find.byKey(const ValueKey('admin-talk-input'));
  final talkBack = find.byKey(const ValueKey('admin-talk-back'));
  final question = find.byKey(const ValueKey('admin-question-text-Q-3'));

  List<Object?> talkSent() => [
    for (final m in rig.repo.sent)
      if (m['kind'] == 'talk') m['text'],
  ];
  List<Object?> answersSent() => [
    for (final m in rig.repo.sent)
      if (m.containsKey('answer')) '${m['id']}=${m['answer']}',
  ];

  Future<void> begin(WidgetTester t, Map<String, String> stored) async {
    rig.entry = true;
    rig.useClock();
    store = GatedDraftStore(stored)..hold();
    rig.spy = store;
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
  }

  Future<void> openTalk(WidgetTester t) async {
    if (talkBack.evaluate().isEmpty) {
      await rig.tapTab(t, 'Talk');
      await t.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
      await t.pumpAndSettle();
    }
    expect(talkBack, findsOneWidget, reason: 'setup: the conversation is open');
  }

  Future<void> closeTalk(WidgetTester t) async {
    await t.tap(talkBack);
    await t.pumpAndSettle();
  }

  Future<void> sendTalk(WidgetTester t) async {
    await openTalk(t);
    expect(store.loads, greaterThan(0), reason: 'setup: the read runs');
    await t.enterText(talkBox, 'New words');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('admin-talk-send')));
    await t.pump(const Duration(milliseconds: 100));
    expect(talkSent(), ['New words'], reason: 'setup: it left');
  }

  Future<void> sendAnswer(WidgetTester t) async {
    await rig.openRow(t, 'Q-3');
    expect(store.loads, greaterThan(0), reason: 'setup: the read runs');
    await rig.writeAndSave(t, 'Q-3', 'New words');
    await rig.tapBack(t);
    await t.tap(find.byKey(const ValueKey('admin-send-sub-chat|s3')));
    await t.pump(const Duration(milliseconds: 100));
    expect(answersSent(), ['Q-3=New words'], reason: 'setup: it left');
    final a = rig.container.read(adminPanelsProvider).answers.last;
    confirmation = okResult(a.epoch, a.upSeq);
  }

  Future<void> readEnds(WidgetTester t) async {
    store.release();
    await t.pump();
    await rig.advance(t, const Duration(seconds: 2));
  }

  Future<void> lock(WidgetTester t) async {
    rig.toBackground(t);
    await t.pump(const Duration(seconds: 1));
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isFalse,
      reason: 'setup: locked',
    );
  }

  Future<void> unlock(WidgetTester t) async {
    rig.loadFresh(items());
    rig.toForeground(t);
    await t.pumpAndSettle();
    expect(rig.unlock.calls, 2, reason: 'setup: unlocked again');
  }

  /// The message went out once, the box is empty and stays empty.
  Future<void> talkIsClean(WidgetTester t) async {
    await openTalk(t);
    for (var i = 0; i < 2; i++) {
      expect(
        t.widget<TextField>(talkBox).controller!.text,
        '',
        reason: 'the box is empty',
      );
      await rig.advance(t, const Duration(seconds: 2));
      await closeTalk(t);
      await openTalk(t);
    }
    expect(talkSent(), ['New words'], reason: 'sent once');
    expect(store.saved.containsKey('talk:c1'), isFalse, reason: 'no draft');
  }

  /// The computer confirms the answer: nothing of it is left on the phone.
  Future<void> confirmedAndClean(WidgetTester t) async {
    await rig.deliver(t, [confirmation]);
    await rig.advance(t, const Duration(seconds: 2));
    expect(find.text('old words'), findsNothing);
    expect(find.text('New words'), findsNothing);
    expect(answersSent(), ['Q-3=New words'], reason: 'sent once');
    expect(store.saved.toString(), isNot(contains('old words')));
    expect(store.saved.toString(), isNot(contains('New words')));
  }

  for (final stored in [
    const <String, String>{},
    const {'talk:c1': 'old words'},
  ]) {
    final what = stored.isEmpty ? 'no old draft' : 'an old draft';
    rig.scene(
      'Talk, $what: sent during the first read: once, and no text comes back',
      (tester) async {
        await begin(tester, stored);
        await sendTalk(tester);
        await readEnds(tester);
        await talkIsClean(tester);
      },
    );
    rig.scene(
      'Talk, $what: sent, locked, the read ends while locked: no text comes back',
      (tester) async {
        await begin(tester, stored);
        await sendTalk(tester);
        await lock(tester);
        await readEnds(tester);
        await unlock(tester);
        await talkIsClean(tester);
      },
    );
    rig.scene(
      'Talk, $what: sent, locked, the read ends after the unlock: no text comes back',
      (tester) async {
        await begin(tester, stored);
        await sendTalk(tester);
        await lock(tester);
        await unlock(tester);
        await readEnds(tester);
        await talkIsClean(tester);
      },
    );
  }

  for (final stored in [
    const <String, String>{},
    const {'q:Q-3': 'old words'},
  ]) {
    final what = stored.isEmpty ? 'no old draft' : 'an old draft';
    rig.scene(
      'a question, $what: sent during the first read: once, and no text comes back',
      (tester) async {
        await begin(tester, stored);
        await sendAnswer(tester);
        await readEnds(tester);
        expect(find.text('old words'), findsNothing);
        await confirmedAndClean(tester);
        expect(question, findsNothing, reason: 'no open box with a text');
      },
    );
    rig.scene(
      'a question, $what: sent, locked, the read ends while locked: no text comes back',
      (tester) async {
        await begin(tester, stored);
        await sendAnswer(tester);
        await lock(tester);
        await readEnds(tester);
        await unlock(tester);
        if (find.text('text Q-9').evaluate().isEmpty) {
          await rig.tapTab(tester, 'Questions');
        }
        expect(find.text('old words'), findsNothing);
        await confirmedAndClean(tester);
        expect(question, findsNothing, reason: 'no open box with a text');
      },
    );
    rig.scene(
      'a question, $what: sent, locked, the read ends after the unlock: no text comes back',
      (tester) async {
        await begin(tester, stored);
        await sendAnswer(tester);
        await lock(tester);
        await unlock(tester);
        await readEnds(tester);
        if (find.text('text Q-9').evaluate().isEmpty) {
          await rig.tapTab(tester, 'Questions');
        }
        expect(find.text('old words'), findsNothing);
        await confirmedAndClean(tester);
        expect(question, findsNothing, reason: 'no open box with a text');
      },
    );
  }
}

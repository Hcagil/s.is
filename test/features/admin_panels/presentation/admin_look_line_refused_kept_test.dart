import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_questions_rig.dart';

void main() {
  const size = Size(412, 1600);
  const words = 'my own words';
  final rig = QRig();
  final notSent = find.text('Not sent');
  final resend = find.text('Resend');
  Finder key(String k) => find.byKey(ValueKey(k));
  List<AdminItem> items() => [
    rig.convItem('c1'),
    rig.q('Q-1', topic: 'chat', sub: 's1', at: 3),
  ];

  Future<void> start(WidgetTester t) async {
    rig.entry = true;
    rig.useClock();
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
  }

  Future<void> openChat(WidgetTester t) async {
    await rig.tapTab(t, 'Talk');
    if (key('admin-conv-tile-c1').evaluate().isNotEmpty) {
      await t.tap(key('admin-conv-tile-c1'));
      await t.pumpAndSettle();
    }
    expect(
      key('admin-talk-input'),
      findsOneWidget,
      reason: 'setup: the chat is open',
    );
  }

  Future<void> openQuestion(WidgetTester t) async {
    await rig.tapTab(t, 'Questions');
    await rig.openRow(t, 'Q-1');
  }

  final ways = <String, Future<void> Function(WidgetTester)>{
    'after a lock': (WidgetTester t) async {
      rig.toBackground(t);
      await t.pump(const Duration(seconds: 1));
      expect(
        rig.container.read(adminPanelsProvider).hasSnapshot,
        isFalse,
        reason: 'setup: locked',
      );
      rig.loadFresh(items());
      rig.toForeground(t);
      await t.pumpAndSettle();
    },
    'after a restart': (WidgetTester t) async {
      rig.loadFresh(items());
      await rig.restart(t, size: size, killed: true);
    },
  };

  void refusedLine() {
    expect(notSent, findsOneWidget);
    expect(
      find.text("You don't have permission to do that."),
      findsOneWidget,
      reason: 'the reason is named',
    );
    expect(resend, findsOneWidget);
  }

  bool line(Map<String, Object?> m) => m['text'] == words;
  bool answer(Map<String, Object?> m) => m.containsKey('answer');

  /// [before]: the tries when it was refused. One tap may ask twice with the same id.
  Future<void> resendOnce(
    WidgetTester t,
    bool Function(Map<String, Object?>) mine,
    int before,
  ) async {
    List<Map<String, Object?>> tries() => rig.repo.sent.where(mine).toList();
    expect(tries(), hasLength(before), reason: 'not sent again by itself');
    rig.repo.sendResult = null;
    await t.tap(resend);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(notSent, findsNothing);
    expect(resend, findsNothing);
    expect(tries(), hasLength(before + 1), reason: 'sent once more');
    expect(
      tries().map((m) => m['answer_id']).toSet(),
      hasLength(1),
      reason: 'the same id',
    );
  }

  for (final way in ways.entries) {
    rig.scene(
      'look 16: a refused chat line is still Not sent ${way.key}; Resend sends it once',
      (t) async {
        await start(t);
        await openChat(t);
        rig.repo.sendResult = const Err(DeniedFailure());
        await t.enterText(key('admin-talk-input'), words);
        await t.pump();
        await t.tap(key('admin-talk-send'));
        await t.pumpAndSettle();
        refusedLine();
        final before = rig.repo.sent.where(line).length;
        await rig.advance(t, const Duration(seconds: 90));
        await way.value(t);
        await openChat(t);
        refusedLine();
        expect(
          find.textContaining(words, findRichText: true),
          findsOneWidget,
          reason: 'in the chat only, not also in the box',
        );
        await resendOnce(t, line, before);
        expect(find.textContaining(words, findRichText: true), findsOneWidget);
      },
    );

    rig.scene(
      'look 26: a refused answer is still Not sent ${way.key}; Resend sends it once',
      (t) async {
        await start(t);
        await openQuestion(t);
        await rig.pick(t, 'b');
        await rig.tapBack(t);
        rig.repo.sendResult = const Err(DeniedFailure());
        await t.tap(key('admin-send-sub-chat|s1'));
        await t.pumpAndSettle();
        await openQuestion(t);
        refusedLine();
        final before = rig.repo.sent.where(answer).length;
        await rig.advance(t, const Duration(seconds: 90));
        await way.value(t);
        await openQuestion(t);
        refusedLine();
        await resendOnce(t, answer, before);
      },
    );
  }
}

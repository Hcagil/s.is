import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_questions_rig.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

void main() {
  final rig = QRig();
  setUp(rig.setUp);

  rig.scene('typing saves a draft after the debounce', (tester) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    await tester.enterText(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      'half an answer',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(rig.spy.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(rig.spy.saved, equals({'q:Q-1': 'half an answer'}));
  });

  rig.scene('a saved draft is restored into the box', (tester) async {
    rig.setUp(drafts: {'q:Q-1': 'saved answer'});
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    expect(find.text('saved answer'), findsOneWidget);
    expect(find.text('Send (1)'), findsNothing);
  });

  rig.scene('a choice question restores a draft into Other', (tester) async {
    rig.setUp(drafts: {'q:Q-1': 'my own words'});
    rig.load([rig.q('Q-1', topic: 'chat', sub: 's1', at: 1)]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    final box = find.byKey(const ValueKey('admin-question-text-Q-1'));
    expect(box, findsOneWidget);
    expect(find.text('my own words'), findsOneWidget);
  });

  rig.scene('leaving the page and coming back restores', (tester) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    await tester.enterText(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      'left half',
    );
    await tester.pump(const Duration(milliseconds: 50));
    await rig.tapBack(tester);
    await tester.pump(const Duration(milliseconds: 700));
    expect(rig.spy.saved, equals({'q:Q-1': 'left half'}));

    await rig.openRow(tester, 'Q-1');
    expect(find.text('left half'), findsOneWidget);
  });

  rig.scene('a successful send clears the draft', (tester) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    await rig.writeAndSave(tester, 'Q-1', 'will send');
    await rig.tapBack(tester);
    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
    expect(rig.repo.sent.length, 1);
    expect(rig.spy.saved, isEmpty);
  });

  rig.scene('a failed send keeps the draft', (tester) async {
    rig.repo.sendResult = Err<AdminSentRef?>(const NetworkFailure('x'));
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    await rig.writeAndSave(tester, 'Q-1', 'will send');
    await rig.tapBack(tester);
    await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(rig.spy.saved, equals({'q:Q-1': 'will send'}));
  });

  rig.scene('the box is capped at 3000 characters', (tester) async {
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    final long = 'x' * 9000;
    await tester.enterText(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      long,
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    final controller = tester
        .widget<TextField>(
          find.byKey(const ValueKey('admin-question-text-Q-1')),
        )
        .controller!;
    expect(controller.text.length, 3000);
    expect(rig.spy.saved['q:Q-1']!.length, 3000);
  });

  rig.scene('blank text removes the draft', (tester) async {
    rig.setUp(drafts: {'q:Q-1': 'old'});
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    await tester.enterText(
      find.byKey(const ValueKey('admin-question-text-Q-1')),
      '   ',
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(rig.spy.saved, isEmpty);
  });

  rig.scene('a restored draft is not sent until Save', (tester) async {
    rig.setUp(drafts: {'q:Q-1': 'old words'});
    rig.load([
      rig.q(
        'Q-1',
        topic: 'chat',
        sub: 's1',
        at: 1,
        kind: 'text',
        answers: const [],
      ),
    ]);
    await rig.open(tester, size: const Size(412, 800));
    await rig.openRow(tester, 'Q-1');

    await rig.tapBack(tester);
    await tester.tap(
      find.byKey(const ValueKey('admin-send-sub-chat|s1')),
      warnIfMissed: false,
    );
    expect(rig.repo.sent, isEmpty);
  });
}

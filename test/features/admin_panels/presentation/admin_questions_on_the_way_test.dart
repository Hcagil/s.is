import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

/// A computer that has not taken the message yet.
class _HeldRepo extends FakeAdminRepository {
  final Completer<void> gate = Completer<void>();

  /// The connection breaks before the computer takes the message.
  bool lost = false;

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final r = await super.send(message);
    if (message.containsKey('answer')) await gate.future;
    return lost ? const Err(NetworkFailure('x')) : r;
  }
}

typedef _Kind = ({
  String id,
  String sub,
  String answer,
  Future<void> Function(WidgetTester) choose,
});

void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(() {
    rig.entry = true;
    rig.useClock();
  });

  AdminItem q1({List<String> answers = const ['a', 'b'], int seq = 1}) =>
      rig.q('Q-1', topic: 'chat', sub: 's1', at: 3, answers: answers, seq: seq);
  AdminItem q2() => rig.q('Q-2', topic: 'chat', sub: 's1', at: 2);
  AdminItem q3() => rig.q(
    'Q-3',
    topic: 'chat',
    sub: 's3',
    at: 1,
    kind: 'text',
    answers: const [],
  );
  AdminItem q9() => rig.q('Q-9', topic: 'chat', sub: 's9', at: 9);
  List<AdminItem> items() => [q1(), q3(), q9()];

  final kinds = <String, _Kind>{
    'an option': (
      id: 'Q-1',
      sub: 's1',
      answer: 'b',
      choose: (t) => rig.pick(t, 'b'),
    ),
    'a written answer': (
      id: 'Q-3',
      sub: 's3',
      answer: 'my words',
      choose: (t) => rig.writeAndSave(t, 'Q-3', 'my words'),
    ),
    'an Other answer': (
      id: 'Q-1',
      sub: 's1',
      answer: 'my own',
      choose: (t) async {
        await t.tap(find.textContaining('Other'));
        await t.pump(const Duration(milliseconds: 400));
        await t.pumpAndSettle();
        await rig.writeAndSave(t, 'Q-1', 'my own');
      },
    ),
  };
  final option = kinds['an option']!;

  List<Object?> answersSent() => [
    for (final m in rig.repo.sent)
      if (m.containsKey('answer')) '${m['id']}=${m['answer']}',
  ];

  Finder sending(WidgetTester t) => find.text(
    AppLocalizations.of(
      t.element(find.byKey(const ValueKey('admin-bottom-bar'))),
    ).adminAnswerSending,
  );
  Finder saved(String id) => find.byKey(ValueKey('admin-question-saved-$id'));

  bool canSend(WidgetTester t, String sub) =>
      find.byKey(ValueKey('admin-send-sub-chat|$sub')).evaluate().isNotEmpty &&
      rig.sendOn(t, 'admin-send-sub-chat|$sub');

  /// Answers one question, sends it and returns what the computer will name
  /// in its result.
  Future<({int epoch, int upSeq})> send(WidgetTester t, _Kind k) async {
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, k.id);
    await k.choose(t);
    await rig.tapBack(t);
    await t.tap(find.byKey(ValueKey('admin-send-sub-chat|${k.sub}')));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    expect(answersSent(), ['${k.id}=${k.answer}'], reason: 'setup: sent');
    expect(sending(t), findsOneWidget, reason: 'setup: shown as sending');
    final a = rig.container.read(adminPanelsProvider).answers.last;
    return (epoch: a.epoch, upSeq: a.upSeq);
  }

  void listIsBack() {
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: the list was read');
    expect(find.text('text Q-9'), findsOneWidget, reason: 'setup: list shown');
  }

  Future<void> restart(
    WidgetTester t, {
    List<AdminItem>? list,
    List<AdminAnswerResult> results = const [],
  }) async {
    rig.loadFresh(list ?? items(), results: results);
    await rig.restart(t, size: size, killed: true);
    listIsBack();
  }

  Future<void> lockAndUnlock(WidgetTester t) async {
    final before = rig.unlock.calls;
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
    expect(rig.unlock.calls, before + 1, reason: 'setup: unlocked again');
    await rig.tapTab(t, 'Questions');
    listIsBack();
  }

  final ways = <String, Future<void> Function(WidgetTester)>{
    'no leaving at all': (t) async {},
    'the app lock': lockAndUnlock,
    'an app restart': restart,
  };

  void onTheWay(WidgetTester t, _Kind k) {
    expect(sending(t), findsOneWidget, reason: 'still on its way');
    expect(canSend(t, k.sub), isFalse, reason: 'cannot be sent a second time');
    expect(answersSent(), ['${k.id}=${k.answer}'], reason: 'sent once');
  }

  /// Ready to send; a tap sends it.
  Future<void> readyAgain(WidgetTester t, _Kind k) async {
    expect(sending(t), findsNothing, reason: 'not on its way any more');
    expect(saved(k.id), findsOneWidget, reason: 'the answer is back');
    expect(canSend(t, k.sub), isTrue, reason: 'it can be sent');
    await rig.advance(t, const Duration(minutes: 5));
    expect(answersSent().length, 1, reason: 'not sent again by itself');
    await t.tap(find.byKey(ValueKey('admin-send-sub-chat|${k.sub}')));
    await t.pumpAndSettle();
    final one = '${k.id}=${k.answer}';
    expect(answersSent(), [one, one], reason: 'the same answer, by the tap');
  }

  Future<void> goneForGood(WidgetTester t, _Kind k) async {
    void gone() {
      expect(sending(t), findsNothing, reason: 'confirmed');
      expect(saved(k.id), findsNothing, reason: 'nothing left to send');
      expect(canSend(t, k.sub), isFalse);
      expect(answersSent().length, 1, reason: 'sent once');
    }

    gone();
    await t.pump(const Duration(seconds: 1));
    expect(
      rig.spy.saved.toString(),
      isNot(contains(k.id)),
      reason: 'deleted from the phone',
    );
    await rig.advance(t, const Duration(minutes: 4));
    gone();
  }

  AdminAnswerResult refused(({int epoch, int upSeq}) a) =>
      failResult(a.epoch, a.upSeq, AdminAnswerCode.notOpen);

  // ---------------------------------------------------------------------------

  for (final way in ways.keys) {
    for (final kind in kinds.keys) {
      final k = kinds[kind]!;
      rig.scene('$way: $kind on its way still shows sending', (tester) async {
        await send(tester, k);
        await ways[way]!(tester);
        onTheWay(tester, k);
      });

      rig.scene('$way: $kind is deleted when the computer confirms it', (
        tester,
      ) async {
        final a = await send(tester, k);
        await ways[way]!(tester);
        onTheWay(tester, k);
        await rig.deliver(tester, [okResult(a.epoch, a.upSeq)]);
        await goneForGood(tester, k);
      });

      rig.scene('$way: $kind is ready again when the computer refuses it', (
        tester,
      ) async {
        final a = await send(tester, k);
        await ways[way]!(tester);
        await rig.deliver(tester, [refused(a)]);
        await readyAgain(tester, k);
      });

      rig.scene(
        '$way: $kind is ready again after 3 minutes without a result, not before',
        (tester) async {
          await send(tester, k);
          await ways[way]!(tester);
          await rig.advance(tester, const Duration(minutes: 2, seconds: 55));
          await rig.deliver(tester, const []);
          onTheWay(tester, k);
          await rig.advance(tester, const Duration(seconds: 10));
          await rig.deliver(tester, const []);
          await readyAgain(tester, k);
        },
      );
    }
  }

  final retry = find.byKey(const ValueKey('admin-answer-retry'));
  List<Map<String, Object?>> messages() => [
    for (final m in rig.repo.sent)
      if (m.containsKey('answer')) m,
  ];

  Future<void> sendAgain(WidgetTester t, _Kind k) async {
    expect(retry, findsOneWidget, reason: 'setup: Send again is offered');
    // A later moment: a new message would get another answer id.
    await rig.advance(t, const Duration(seconds: 5));
    await t.tap(retry);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    final m = messages();
    expect(m, hasLength(2), reason: 'sent once more');
    expect(m[0]['answer_id'], isNotNull);
    expect(
      m[1],
      equals(m[0]),
      reason: 'the same message with the same answer id',
    );
    expect(sending(t), findsOneWidget, reason: 'on its way again');
    expect(retry, findsNothing);
    expect(canSend(t, k.sub), isFalse);
    final a = rig.container.read(adminPanelsProvider).answers.last;
    await rig.deliver(t, [okResult(a.epoch, a.upSeq)]);
    void gone() {
      expect(sending(t), findsNothing);
      expect(retry, findsNothing);
      expect(saved(k.id), findsNothing);
      expect(canSend(t, k.sub), isFalse);
      expect(messages(), hasLength(2));
    }

    gone();
    await t.pump(const Duration(seconds: 1));
    expect(
      rig.spy.saved.toString(),
      isNot(contains(k.id)),
      reason: 'deleted from the phone',
    );
    await rig.advance(t, const Duration(minutes: 4));
    gone();
  }

  for (final way in ['the app lock', 'an app restart']) {
    for (final kind in kinds.keys) {
      final k = kinds[kind]!;
      rig.scene(
        '$way: $kind refused, then Send again: the same message, sent once',
        (tester) async {
          final a = await send(tester, k);
          await ways[way]!(tester);
          await rig.deliver(tester, [refused(a)]);
          await sendAgain(tester, k);
        },
      );

      rig.scene(
        '$way: $kind after 3 minutes, then Send again: the same message, sent once',
        (tester) async {
          await send(tester, k);
          await ways[way]!(tester);
          await rig.advance(tester, const Duration(minutes: 3, seconds: 5));
          await rig.deliver(tester, const []);
          await sendAgain(tester, k);
        },
      );
    }
  }

  // Single scenes, all with `option`:

  /// Home reads the results while the unlock is refused.
  Future<void> readWhileLocked(
    WidgetTester t,
    List<AdminAnswerResult> results,
  ) async {
    rig.unlock.result = AdminUnlockResult.cancelled;
    rig.loadFresh(items(), results: results);
    await rig.restart(t, size: size, killed: true, locked: true);
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: home read them');
    final state = rig.container.read(adminPanelsProvider);
    expect(state.hasSnapshot, isFalse, reason: 'setup: locked');
    rig.unlock.result = AdminUnlockResult.ok;
  }

  List<AdminAnswerResult> withOthers(AdminAnswerResult mine, int others) => [
    mine,
    for (var i = 0; i < others; i++) okResult(mine.epoch, 1000 + i),
  ];

  rig.scene(
    'confirmed while closed, with 99 later results: it does not come back',
    (tester) async {
      final a = await send(tester, option);
      await readWhileLocked(tester, withOthers(okResult(a.epoch, a.upSeq), 99));
      await restart(tester);
      await goneForGood(tester, option);
    },
  );

  rig.scene(
    'confirmed while closed, with 100 later results: ready after 3 minutes, never sent by itself',
    (tester) async {
      final a = await send(tester, option);
      await readWhileLocked(
        tester,
        withOthers(okResult(a.epoch, a.upSeq), 100),
      );
      await restart(tester);
      onTheWay(tester, option);
      await rig.advance(tester, const Duration(minutes: 3, seconds: 5));
      await rig.deliver(tester, const []);
      await readyAgain(tester, option);
    },
  );

  rig.scene('the app was closed for 10 minutes without a result: ready again', (
    tester,
  ) async {
    await send(tester, option);
    rig.now = rig.now.add(const Duration(minutes: 10));
    await restart(tester);
    await rig.deliver(tester, const []);
    await readyAgain(tester, option);
  });

  rig.scene(
    'the confirmation came while the app was closed: it does not come back',
    (tester) async {
      final a = await send(tester, option);
      rig.now = rig.now.add(const Duration(minutes: 10));
      await restart(tester, results: [okResult(a.epoch, a.upSeq)]);
      await goneForGood(tester, option);
    },
  );

  rig.scene('the refusal came while the app was closed: ready again', (
    tester,
  ) async {
    final a = await send(tester, option);
    await restart(tester, results: [refused(a)]);
    await readyAgain(tester, option);
  });

  rig.scene('refused, then the app is killed: still ready', (tester) async {
    final a = await send(tester, option);
    await rig.deliver(tester, [refused(a)]);
    await tester.pump(const Duration(seconds: 1));
    await restart(tester);
    await readyAgain(tester, option);
  });

  rig.scene('3 minutes passed, then the app is killed: still ready', (
    tester,
  ) async {
    await send(tester, option);
    await rig.advance(tester, const Duration(minutes: 3, seconds: 5));
    await rig.deliver(tester, const []);
    await tester.pump(const Duration(seconds: 1));
    await restart(tester);
    await readyAgain(tester, option);
  });

  rig.scene('confirmed after the 3 minutes: deleted, not ready any more', (
    tester,
  ) async {
    final a = await send(tester, option);
    await rig.advance(tester, const Duration(minutes: 3, seconds: 5));
    await rig.deliver(tester, const []);
    expect(canSend(tester, 's1'), isTrue, reason: 'setup: ready again');
    await rig.deliver(tester, [okResult(a.epoch, a.upSeq)]);
    await goneForGood(tester, option);
  });

  rig.scene('closed twice while on its way: still sending', (tester) async {
    await send(tester, option);
    await restart(tester);
    await restart(tester);
    onTheWay(tester, option);
  });

  rig.scene(
    'refused after its question changed: the old answer does not come back',
    (tester) async {
      final a = await send(tester, option);
      await restart(
        tester,
        list: [
          q1(answers: const ['c', 'd'], seq: 2),
          q3(),
          q9(),
        ],
      );
      await rig.deliver(tester, [refused(a)]);
      expect(saved('Q-1'), findsNothing);
      expect(canSend(tester, 's1'), isFalse);
      expect(answersSent().length, 1);
    },
  );

  rig.scene(
    'two answers sent together, one confirmed and one refused after a restart: only the refused one is ready',
    (tester) async {
      rig.load([q1(), q2(), q9()]);
      await rig.open(tester, size: size);
      for (final id in ['Q-1', 'Q-2']) {
        await rig.openRow(tester, id);
        await rig.pick(tester, 'a');
        final back = find.byKey(const ValueKey('admin-questions-back'));
        if (back.evaluate().isNotEmpty) await rig.tapBack(tester);
      }
      await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(answersSent().toSet(), {'Q-1=a', 'Q-2=a'}, reason: 'setup');
      final list = rig.container.read(adminPanelsProvider).answers;
      final first = list.firstWhere((a) => a.message['id'] == 'Q-1');
      final second = list.firstWhere((a) => a.message['id'] == 'Q-2');
      await restart(tester, list: [q1(), q2(), q9()]);
      expect(sending(tester), findsNWidgets(2));
      await rig.deliver(tester, [
        okResult(first.epoch, first.upSeq),
        failResult(second.epoch, second.upSeq, AdminAnswerCode.notOpen),
      ]);
      expect(saved('Q-1'), findsNothing);
      expect(saved('Q-2'), findsOneWidget);
      expect(sending(tester), findsNothing);
      expect(answersSent().length, 2);
    },
  );

  /// Presses Send and locks the app before the computer took the message.
  Future<_HeldRepo> lockWhileSending(WidgetTester t, _Kind k) async {
    final held = _HeldRepo();
    rig.repo = held;
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, k.id);
    await k.choose(t);
    await rig.tapBack(t);
    await t.tap(find.byKey(ValueKey('admin-send-sub-chat|${k.sub}')));
    await t.pump(const Duration(milliseconds: 100));
    expect(answersSent(), ['${k.id}=${k.answer}'], reason: 'setup: it left');
    rig.toBackground(t);
    await t.pump(const Duration(seconds: 1));
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isFalse,
      reason: 'setup: locked',
    );
    return held;
  }

  Future<void> unlockAgain(WidgetTester t) async {
    rig.loadFresh(items());
    rig.toForeground(t);
    await t.pumpAndSettle();
    await rig.tapTab(t, 'Questions');
    listIsBack();
  }

  Future<void> confirmFirst(WidgetTester t) =>
      rig.deliver(t, [okResult(1, rig.repo.nextUpSeq - 1)]);

  for (final kind in kinds.keys) {
    final k = kinds[kind]!;
    rig.scene(
      'locked during the send, taken while locked: $kind is still on its way',
      (tester) async {
        final held = await lockWhileSending(tester, k);
        held.gate.complete();
        await tester.pump(const Duration(seconds: 1));
        await unlockAgain(tester);
        onTheWay(tester, k);
        await confirmFirst(tester);
        await goneForGood(tester, k);
      },
    );

    rig.scene(
      'locked during the send, taken while locked, then killed: $kind is still on its way',
      (tester) async {
        final held = await lockWhileSending(tester, k);
        held.gate.complete();
        await tester.pump(const Duration(seconds: 1));
        // A real start is in the foreground.
        await tester.pumpWidget(const SizedBox());
        rig.toForeground(tester);
        await restart(tester);
        onTheWay(tester, k);
        await confirmFirst(tester);
        await goneForGood(tester, k);
      },
    );

    rig.scene(
      'locked during the send, taken after the unlock: $kind is on its way',
      (tester) async {
        final held = await lockWhileSending(tester, k);
        await unlockAgain(tester);
        expect(answersSent().length, 1, reason: 'not sent by itself');
        held.gate.complete();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        onTheWay(tester, k);
        await confirmFirst(tester);
        await goneForGood(tester, k);
      },
    );

    rig.scene(
      'locked during the send, the connection breaks: $kind is ready again',
      (tester) async {
        final held = await lockWhileSending(tester, k);
        held.lost = true;
        held.gate.complete();
        await tester.pump(const Duration(seconds: 1));
        held.lost = false;
        await unlockAgain(tester);
        await readyAgain(tester, k);
      },
    );

    rig.scene('locked during the send: nothing of $kind is left in memory', (
      tester,
    ) async {
      final held = await lockWhileSending(tester, k);
      held.gate.complete();
      await tester.pump(const Duration(seconds: 1));
      expect(
        rig.spy.saved.toString(),
        contains(k.id),
        reason: 'setup: stored on the phone',
      );
      expect(rig.container.read(adminPanelsProvider).answers, isEmpty);
      rig.spy.saved = {};
      await unlockAgain(tester);
      expect(sending(tester), findsNothing);
      expect(saved(k.id), findsNothing);
      expect(canSend(tester, k.sub), isFalse);
    });
  }

  rig.scene(
    // Before: ready to send again after 3 minutes. Now (Q-M-00695, m-2735)
    // it goes by itself after the unlock, with the same id.
    'killed before the computer took the message: it goes by itself, with the same id',
    (tester) async {
      final held = _HeldRepo();
      rig.repo = held;
      rig.rebuild();
      rig.load(items());
      await rig.open(tester, size: size);
      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'b');
      await rig.tapBack(tester);
      await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
      await tester.pump(const Duration(seconds: 1));
      expect(answersSent(), ['Q-1=b'], reason: 'setup: it left');
      await restart(tester);
      held.gate.complete();
      expect(
        sending(tester).evaluate().length + saved('Q-1').evaluate().length,
        1,
        reason: 'the answer is not lost',
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      final tries = messages();
      expect(tries, hasLength(2), reason: 'it went once more by itself');
      expect(
        {for (final m in tries) m['answer_id']},
        hasLength(1),
        reason: 'the same id: the computer applies it once',
      );
      expect(sending(tester), findsOneWidget);
      final a = rig.container.read(adminPanelsProvider).answers.last;
      await rig.deliver(tester, [okResult(a.epoch, a.upSeq)]);
      await rig.advance(tester, const Duration(minutes: 5));
      expect(sending(tester), findsNothing, reason: 'confirmed');
      expect(saved('Q-1'), findsNothing, reason: 'nothing left to send');
      expect(messages(), hasLength(2), reason: 'not sent again');
    },
  );
}

// test/features/admin_panels/presentation/admin_questions_unsent_dropped_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_owner_wipe.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/admin_panels/application/admin_panels_state.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

const me = Member(userId: 'u1', displayName: 'Maya');

class _Session extends SessionController {
  static SessionState initial = const SignedOut();

  @override
  Future<SessionState> build() async => initial;

  void emit(SessionState s) => state = AsyncData(s);
}

void main() {
  final rig = QRig();
  setUp(() {
    rig.extra = const [];
    // As in the app: the home screen keeps fetching under the panels.
    rig.entry = true;
    rig.setUp();
  });

  const size = Size(412, 1600);
  Finder saved(String id) => find.byKey(ValueKey('admin-question-saved-$id'));
  Finder box(String id) => find.byKey(ValueKey('admin-question-text-$id'));
  List<Object?> answersSent() => [
    for (final m in rig.repo.sent)
      if (m.containsKey('answer')) '${m['id']}=${m['answer']}',
  ];

  AdminItem q1({
    String? question,
    List<String> answers = const ['a', 'b'],
    int at = 3,
    int seq = 1,
  }) => rig.q(
    'Q-1',
    topic: 'chat',
    sub: 's1',
    at: at,
    seq: seq,
    question: question,
    answers: answers,
  );
  AdminItem q3({String? question, int seq = 1}) => rig.q(
    'Q-3',
    topic: 'chat',
    sub: 's3',
    at: 1,
    seq: seq,
    question: question,
    kind: 'text',
    answers: const [],
  );
  AdminItem q9() => rig.q('Q-9', topic: 'chat', sub: 's9', at: 9);

  Future<void> choose(WidgetTester t) async {
    rig.load([q1(), q3(), q9()]);
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-1');
    await rig.pick(t, 'a');
    await rig.tapBack(t);
    await rig.openRow(t, 'Q-3');
    await t.enterText(box('Q-3'), 'half a thought');
    await t.pump(const Duration(seconds: 1));
    await rig.tapBack(t);
    expect(saved('Q-1'), findsOneWidget, reason: 'setup: chosen');
    expect(
      rig.spy.saved.toString(),
      contains('half a thought'),
      reason: 'setup: typed text stored',
    );
  }

  Future<void> restartWith(WidgetTester t, List<AdminItem> items) async {
    await t.pump(const Duration(seconds: 1));
    // A new row number: an old one is ignored and the stored list is shown.
    final n = rig.nextRow++;
    rig.repo.fetchQueue = [
      [snapRow(n, n, snapId: 's$n', cursor: 10 + n, items: items)],
    ];
    await rig.restart(t, size: size, killed: true);
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: the list was read');
    expect(
      find.text('text Q-9'),
      findsOneWidget,
      reason: 'setup: the questions are back',
    );
  }

  Future<void> optionGone(WidgetTester t) async {
    expect(saved('Q-1'), findsNothing, reason: 'the old choice is dropped');
    expect(
      rig.sendOn(t, 'admin-send-sub-chat|s1'),
      isFalse,
      reason: 'nothing to send',
    );
    expect(answersSent(), isEmpty);
  }

  Future<void> textGone(WidgetTester t, String title) async {
    await t.tap(find.text(title));
    await t.pumpAndSettle();
    expect(box('Q-3'), findsOneWidget, reason: 'setup: the box');
    expect(
      t.widget<TextField>(box('Q-3')).controller!.text,
      isEmpty,
      reason: 'the old text is dropped',
    );
    expect(answersSent(), isEmpty);
  }

  /// The options of Q-1 stand on its page in this order.
  Future<void> optionsAre(WidgetTester t, String first, String second) async {
    await rig.openRow(t, 'Q-1');
    expect(
      t.getTopLeft(find.text(first)).dy,
      lessThan(t.getTopLeft(find.text(second)).dy),
      reason: 'setup: the new options arrived',
    );
  }

  AdminItem closed(String id, int seq) => qItem(id, seq: seq, removed: true);

  rig.scene(
    'the options changed while the panels are open: the choice is dropped',
    (tester) async {
      await choose(tester);
      await rig.deliver(
        tester,
        const [],
        items: [
          q1(answers: const ['c', 'd'], seq: 2),
        ],
      );
      await optionGone(tester);
    },
  );

  rig.scene(
    'the question text changed while the panels are open: the choice is dropped',
    (tester) async {
      await choose(tester);
      await rig.deliver(
        tester,
        const [],
        items: [q1(question: 'new words 1', seq: 2)],
      );
      expect(find.text('new words 1'), findsOneWidget, reason: 'setup');
      await optionGone(tester);
    },
  );

  rig.scene(
    'the question text changed while the panels are open: the typed text is dropped',
    (tester) async {
      await choose(tester);
      await rig.deliver(
        tester,
        const [],
        items: [q3(question: 'new words 3', seq: 2)],
      );
      await textGone(tester, 'new words 3');
    },
  );

  rig.scene(
    'the options changed while the app was closed: the choice is dropped',
    (tester) async {
      await choose(tester);
      await restartWith(tester, [
        q1(answers: const ['c', 'd'], seq: 2),
        q3(),
        q9(),
      ]);
      await optionGone(tester);
      await optionsAre(tester, 'c', 'd');
    },
  );

  rig.scene(
    'the options changed places while the app was closed: the choice is dropped',
    (tester) async {
      await choose(tester);
      await restartWith(tester, [
        q1(answers: const ['b', 'a'], seq: 2),
        q3(),
        q9(),
      ]);
      await optionGone(tester);
      await optionsAre(tester, 'b', 'a');
    },
  );

  rig.scene(
    'the question text changed while the app was closed: choice and typed text are dropped',
    (tester) async {
      await choose(tester);
      await restartWith(tester, [
        q1(question: 'new words 1', seq: 2),
        q3(question: 'new words 3', seq: 2),
        q9(),
      ]);
      await optionGone(tester);
      await textGone(tester, 'new words 3');
    },
  );

  rig.scene(
    'closed on the computer while the panels are open, then opened again: nothing comes back',
    (tester) async {
      await choose(tester);
      await rig.deliver(
        tester,
        const [],
        items: [closed('Q-1', 2), closed('Q-3', 2)],
      );
      expect(find.text('text Q-1'), findsNothing, reason: 'setup: closed');
      expect(answersSent(), isEmpty);
      await rig.deliver(tester, const [], items: [q1(seq: 3), q3(seq: 3)]);
      await optionGone(tester);
      await textGone(tester, 'text Q-3');
    },
  );

  rig.scene(
    'closed on the computer, app restarted, then opened again: nothing comes back',
    (tester) async {
      await choose(tester);
      await rig.deliver(
        tester,
        const [],
        items: [closed('Q-1', 2), closed('Q-3', 2)],
      );
      await restartWith(tester, [q9()]);
      await rig.deliver(tester, const [], items: [q1(seq: 3), q3(seq: 3)]);
      await optionGone(tester);
      await textGone(tester, 'text Q-3');
    },
  );

  rig.scene('only the time and place of a question changed: the choice stays', (
    tester,
  ) async {
    await choose(tester);
    await rig.deliver(tester, const [], items: [q1(at: 7, seq: 2)]);
    expect(saved('Q-1'), findsOneWidget);
    await restartWith(tester, [q1(at: 7, seq: 2), q3(), q9()]);
    expect(saved('Q-1'), findsOneWidget, reason: 'the same question');
    expect(answersSent(), isEmpty);
  });

  rig.scene('the phone is unlinked: choices and typed text are deleted', (
    tester,
  ) async {
    await choose(tester);
    rig.repo.sendResult = const Err(DeniedFailure());
    rig.repo.statusResult = const Ok(
      AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
    );
    await rig.container
        .read(adminPanelsProvider.notifier)
        .sendTalk('x', conv: 'c:1');
    await tester.pump(const Duration(seconds: 1));
    expect(
      rig.container.read(adminPanelsProvider).gate,
      AdminGate.link,
      reason: 'setup: unlinked',
    );
    expect(rig.spy.saved, isEmpty, reason: 'nothing left on the phone');
    rig.repo.sendResult = null;
    rig.repo.statusResult = const Ok(
      AdminStatus(AdminLinkPhase.linked, epoch: 1),
    );
    await restartWith(tester, [q1(), q3(), q9()]);
    await optionGone(tester);
    await textGone(tester, 'text Q-3');
  });

  rig.scene('signing out: choices and typed text are deleted', (tester) async {
    _Session.initial = const Allowed(me);
    rig.extra = [sessionControllerProvider.overrideWith(_Session.new)];
    rig.setUp();
    rig.container.listen(adminOwnerWipeProvider, (_, _) {});
    await rig.container.read(sessionControllerProvider.future);
    await choose(tester);
    (rig.container.read(sessionControllerProvider.notifier) as _Session).emit(
      const SignedOut(),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(rig.spy.saved, isEmpty, reason: 'nothing left on the phone');
    // Signing out also ended the link: the owner links the phone again.
    rig.repo.statusResult = const Ok(
      AdminStatus(AdminLinkPhase.linked, epoch: 1),
    );
    await restartWith(tester, [q1(), q3(), q9()]);
    await optionGone(tester);
    await textGone(tester, 'text Q-3');
  });

  rig.scene(
    'the options changed after the choice: pressing Send sends no wrong answer',
    (tester) async {
      rig.load([q1(), rig.q('Q-2', topic: 'chat', sub: 's1', at: 2), q9()]);
      await rig.open(tester, size: size);
      await rig.openRow(tester, 'Q-1');
      await rig.pick(tester, 'a');
      await rig.tapBack(tester);
      await rig.deliver(
        tester,
        const [],
        items: [
          q1(answers: const ['no', 'yes'], seq: 2),
        ],
      );
      if (rig.sendOn(tester, 'admin-send-sub-chat|s1')) {
        await tester.tap(find.byKey(const ValueKey('admin-send-sub-chat|s1')));
        await tester.pumpAndSettle();
      }
      expect(
        answersSent(),
        isEmpty,
        reason: 'the old answer does not fit the new question',
      );
    },
  );
}

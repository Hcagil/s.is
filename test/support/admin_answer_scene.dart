import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import 'package:sis/l10n/app_localizations.dart';

import '../features/admin_panels/application/admin_fakes.dart';
import 'admin_questions_rig.dart';

/// The computer takes an answer only when [gate] opens; no gate: at once.
class HeldAnswerRepo extends FakeAdminRepository {
  Completer<void>? gate;
  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final r = await super.send(message);
    if (message.containsKey('answer')) await gate?.future;
    return r;
  }
}

typedef AnswerKind = ({
  String id,
  String sub,
  String answer,
  Future<void> Function(WidgetTester) choose,
});

/// Questions Q-1 (options), Q-3 (written) and Q-9 on the Questions page, with home underneath.
class AnswerScene {
  AnswerScene(this.rig);
  final QRig rig;
  static const size = Size(412, 1600);
  HeldAnswerRepo get repo => rig.repo as HeldAnswerRepo;

  void setUp() {
    rig.entry = true;
    rig.useClock();
    rig.repo = HeldAnswerRepo();
    rig.rebuild();
  }

  AdminItem q1({
    List<String> answers = const ['a', 'b'],
    String? question,
    int seq = 1,
  }) => rig.q(
    'Q-1',
    topic: 'chat',
    sub: 's1',
    at: 3,
    answers: answers,
    seq: seq,
    question: question,
  );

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

  late final Map<String, AnswerKind> kinds = {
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

  AnswerKind get option => kinds['an option']!;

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

  final Finder retry = find.byKey(const ValueKey('admin-answer-retry'));

  bool canSend(WidgetTester t, String sub) =>
      find.byKey(ValueKey('admin-send-sub-chat|$sub')).evaluate().isNotEmpty &&
      rig.sendOn(t, 'admin-send-sub-chat|$sub');

  /// Answers one question and taps Send; does not wait for the computer.
  Future<void> tapSend(
    WidgetTester t,
    AnswerKind k, {
    List<AdminItem>? list,
  }) async {
    rig.load(list ?? items());
    await rig.open(t, size: size);
    await rig.openRow(t, k.id);
    await k.choose(t);
    await rig.tapBack(t);
    await t.tap(find.byKey(ValueKey('admin-send-sub-chat|${k.sub}')));
    await t.pump(const Duration(milliseconds: 100));
    expect(answersSent(), ['${k.id}=${k.answer}'], reason: 'setup: it left');
  }

  /// Like [tapSend], and the computer takes it; returns what its result will name.
  Future<({int epoch, int upSeq})> send(
    WidgetTester t,
    AnswerKind k, {
    List<AdminItem>? list,
  }) async {
    await tapSend(t, k, list: list);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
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

  /// The app goes to the background and locks.
  Future<void> lock(WidgetTester t) async {
    rig.toBackground(t);
    await t.pump(const Duration(seconds: 1));
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isFalse,
      reason: 'setup: locked',
    );
  }

  /// Back in the app and unlocked, on the Questions page.
  Future<void> unlock(WidgetTester t, {List<AdminItem>? list}) async {
    rig.loadFresh(list ?? items());
    rig.toForeground(t);
    await t.pumpAndSettle();
    await rig.tapTab(t, 'Questions');
    listIsBack();
  }

  void onTheWay(WidgetTester t, AnswerKind k) {
    expect(sending(t), findsOneWidget, reason: 'still on its way');
    expect(canSend(t, k.sub), isFalse, reason: 'cannot be sent a second time');
    expect(answersSent(), ['${k.id}=${k.answer}'], reason: 'sent once');
  }

  Future<void> goneForGood(WidgetTester t, AnswerKind k, {int sent = 1}) async {
    void gone() {
      expect(sending(t), findsNothing, reason: 'confirmed');
      expect(saved(k.id), findsNothing, reason: 'nothing left to send');
      expect(canSend(t, k.sub), isFalse);
      expect(answersSent().length, sent, reason: 'sent once');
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
}

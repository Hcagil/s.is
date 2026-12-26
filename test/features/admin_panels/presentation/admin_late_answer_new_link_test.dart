import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

/// A computer whose answer to a send waits while [held] is set.
class HeldRepo extends FakeAdminRepository {
  Completer<Result<AdminSentRef?>>? held;

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) {
    final wait = held;
    if (wait == null) return super.send(message);
    sent.add(message);
    return wait.future;
  }
}

Finder k(String key) => find.byKey(ValueKey(key));

/// The answer to a send comes only after the computer was linked again: nothing old is offered or shown as sent.
void main() {
  final rig = QRig();
  late HeldRepo repo;

  final task = AdminItem(
    id: 't:T-1',
    kind: 'task',
    seq: 1,
    removed: false,
    fields: {'id': 'T-1', 'name': 'Task one', 'change': 'What it does'},
  );
  List<AdminItem> items() => [
    rig.convItem('c1'),
    task,
    rig.q('Q-9', topic: 'chat', sub: 's9', at: 1),
  ];

  setUp(() {
    rig.entry = true;
    rig.useClock();
    repo = HeldRepo();
    rig.repo = repo;
    rig.rebuild();
    rig.load(items());
  });

  Future<void> frames(WidgetTester t, [Duration d = Duration.zero]) async {
    rig.now = rig.now.add(d);
    await t.pump(d);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> newLink(WidgetTester t) async {
    repo.statusResult = const Ok<AdminStatus?>(
      AdminStatus(AdminLinkPhase.linked, epoch: 2),
    );
    repo.sendEpoch = 2;
    repo.fetchQueue = [
      [snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: items())],
    ];
    unawaited(rig.container.read(adminPanelsProvider.notifier).refresh());
    await frames(t, const Duration(seconds: 6));
    expect(repo.fetchQueue, isEmpty, reason: 'setup: the new list is read');
  }

  void nothingOld(String when) {
    expect(k('admin-answer-retry'), findsNothing, reason: when);
    for (final words in [
      'Sending',
      'Not sent yet',
      'Sent',
      'Sent, not read yet',
    ]) {
      expect(find.text(words), findsNothing, reason: when);
    }
    final state = rig.container.read(adminPanelsProvider);
    expect(state.answers, isEmpty, reason: when);
    expect(state.sentQuestions, isEmpty, reason: when);
  }

  Future<void> talk(WidgetTester t) async {
    if (k('admin-talk-back').evaluate().isEmpty) {
      await rig.tapTab(t, 'Talk');
      await t.tap(k('admin-conv-tile-c1'));
      await t.pumpAndSettle();
    }
  }

  final kinds =
      <
        String,
        ({
          Future<void> Function(WidgetTester) prepare,
          Future<void> Function(WidgetTester) send,
          Future<void> Function(WidgetTester) show,
        })
      >{
        'a Talk message': (
          prepare: (t) async {
            await talk(t);
            await t.enterText(k('admin-talk-input'), 'old message');
            await t.pump(const Duration(milliseconds: 700));
          },
          send: (t) async => await t.tap(k('admin-talk-send')),
          show: (t) async => await talk(t),
        ),
        'a task choice': (
          prepare: (t) async => await rig.tapTab(t, 'Tasks'),
          send: (t) async => unawaited(
            rig.container
                .read(adminPanelsProvider.notifier)
                .decideTask('T-1', go: true),
          ),
          show: (t) async => await rig.tapTab(t, 'Tasks'),
        ),
        'a question answer': (
          prepare: (t) async {
            await rig.openRow(t, 'Q-9');
            await rig.pick(t, 'b');
            await rig.tapBack(t);
          },
          send: (t) async => await t.tap(k('admin-send-sub-chat|s9')),
          show: (t) async => await rig.tapTab(t, 'Questions'),
        ),
      };

  for (final entry in kinds.entries) {
    final name = entry.key;
    final prepare = entry.value.prepare;
    final send = entry.value.send;
    final show = entry.value.show;

    rig.scene(
      '$name: its answer comes after a new link: nothing old is offered or shown as sent',
      (t) async {
        await rig.open(t, size: const Size(412, 1600));
        await prepare(t);
        final held = repo.held = Completer<Result<AdminSentRef?>>();
        await send(t);
        await frames(t);
        expect(repo.sent, hasLength(1), reason: 'setup: on its way');
        await newLink(t);
        repo.held = null;
        held.complete(const Ok(AdminSentRef(1, 1)));
        await frames(t, const Duration(seconds: 1));
        await show(t);
        nothingOld('when the answer came');
        await frames(t, const Duration(minutes: 4));
        nothingOld('4 minutes later');
        expect(repo.sent, hasLength(1), reason: 'nothing old is sent');
      },
    );
  }
}

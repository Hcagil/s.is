import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

/// "Send again" on something the old link never confirmed is gone with a new link.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(() {
    rig.entry = true;
    rig.useClock();
  });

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
  final retry = find.byKey(const ValueKey('admin-answer-retry'));
  final talkBack = find.byKey(const ValueKey('admin-talk-back'));

  List<AdminAnswer> waiting() =>
      rig.container.read(adminPanelsProvider).answers;
  bool unlocked() => rig.container.read(adminPanelsProvider).hasSnapshot;
  int sentOf(String kind) =>
      rig.repo.sent.where((m) => m['kind'] == kind).length;

  Future<void> showTalk(WidgetTester t) async {
    if (talkBack.evaluate().isEmpty) {
      await rig.tapTab(t, 'Talk');
      await t.tap(find.byKey(const ValueKey('admin-conv-tile-c1')));
      await t.pumpAndSettle();
    }
    expect(talkBack, findsOneWidget, reason: 'setup: the conversation is open');
  }

  Future<void> showTasks(WidgetTester t) async {
    await rig.tapTab(t, 'Tasks');
    expect(find.text('Task one'), findsOneWidget, reason: 'setup: the task');
  }

  /// What is sent, and how its page is opened.
  final kinds =
      <
        String,
        ({
          Future<void> Function(WidgetTester) send,
          Future<void> Function(WidgetTester) show,
        })
      >{
        'talk': (
          send: (t) async {
            await showTalk(t);
            await t.enterText(
              find.byKey(const ValueKey('admin-talk-input')),
              'old message',
            );
            await t.pump(const Duration(milliseconds: 700));
            await t.tap(find.byKey(const ValueKey('admin-talk-send')));
            await t.pumpAndSettle();
          },
          show: showTalk,
        ),
        'task': (
          send: (t) async {
            await showTasks(t);
            await rig.container
                .read(adminPanelsProvider.notifier)
                .decideTask('T-1', go: true);
            await t.pumpAndSettle();
          },
          show: showTasks,
        ),
      };

  /// Sent, and never confirmed: after 3 minutes "Send again" is offered.
  Future<void> unconfirmed(WidgetTester t, String kind) async {
    rig.load(items());
    await rig.open(t, size: size);
    await kinds[kind]!.send(t);
    expect(sentOf(kind), 1, reason: 'setup: sent');
    await rig.advance(t, const Duration(minutes: 4));
    expect(retry, findsOneWidget, reason: 'setup: Send again is offered');
    expect(waiting(), isNotEmpty, reason: 'setup: it waits');
  }

  /// The computer was linked again and sends the same list.
  Future<void> newLink(WidgetTester t, {required bool unlinkedFirst}) async {
    final n = rig.container.read(adminPanelsProvider.notifier);
    if (unlinkedFirst) {
      rig.repo.statusResult = const Ok<AdminStatus?>(
        AdminStatus(AdminLinkPhase.unlinked, epoch: 0),
      );
      await n.refresh();
      await rig.advance(t, const Duration(seconds: 6));
      expect(unlocked(), isFalse, reason: 'setup: unlinked');
    }
    rig.repo.statusResult = const Ok<AdminStatus?>(
      AdminStatus(AdminLinkPhase.linked, epoch: 2),
    );
    rig.repo.sendEpoch = 2;
    rig.repo.fetchQueue = [
      [snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: items())],
    ];
    await n.refresh();
    await rig.advance(t, const Duration(seconds: 6));
    expect(rig.repo.fetchQueue, isEmpty, reason: 'setup: the new list is read');
  }

  for (final kind in kinds.keys) {
    rig.scene(
      '$kind, a new link: "Send again" is gone and nothing old is sent',
      (tester) async {
        await unconfirmed(tester, kind);
        await newLink(tester, unlinkedFirst: false);
        expect(unlocked(), isTrue, reason: 'setup');
        await kinds[kind]!.show(tester);
        if (retry.evaluate().isNotEmpty) {
          await tester.tap(retry.first);
          await tester.pumpAndSettle();
        }
        expect(sentOf(kind), 1, reason: 'nothing old is sent');
        expect(retry, findsNothing);
        expect(waiting(), isEmpty);
      },
    );

    rig.scene('$kind, a new link: the waiting entry is gone', (tester) async {
      await unconfirmed(tester, kind);
      await newLink(tester, unlinkedFirst: false);
      expect(waiting(), isEmpty);
      await kinds[kind]!.show(tester);
      expect(retry, findsNothing);
    });

    rig.scene(
      '$kind, unlinked and linked again without a lock: the waiting entry is gone',
      (tester) async {
        await unconfirmed(tester, kind);
        await newLink(tester, unlinkedFirst: true);
        expect(waiting(), isEmpty);
        expect(sentOf(kind), 1);
      },
    );
  }
}

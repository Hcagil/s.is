import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_questions_rig.dart';
import '../../../support/gated_draft_store.dart';
import '../application/admin_fakes.dart';

const size = Size(412, 1600);

void main() {
  final rig = QRig();
  late GatedDraftStore store;

  List<AdminItem> items() => [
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

  final box = find.byKey(const ValueKey('admin-question-text-Q-3'));
  String text(WidgetTester t) => t.widget<TextField>(box).controller!.text;

  Future<void> begin(WidgetTester t, Map<String, String> stored) async {
    rig.entry = true;
    rig.useClock();
    store = GatedDraftStore(stored)..hold();
    rig.spy = store;
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-3');
    expect(
      store.loads,
      greaterThan(0),
      reason: 'setup: the first read is on its way',
    );
    expect(text(t), isEmpty, reason: 'setup');
  }

  Future<void> type(WidgetTester t) async {
    await t.enterText(box, 'New words');
    await t.pump();
    expect(text(t), 'New words', reason: 'setup');
    expect(store.saves, 0, reason: 'setup: nothing written yet');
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
    expect(rig.container.read(adminPanelsProvider).hasSnapshot, isTrue);
  }

  Future<void> toQuestion(WidgetTester t) async {
    if (box.evaluate().isEmpty) {
      if (find.text('text Q-3').evaluate().isEmpty) {
        await rig.tapTab(t, 'Questions');
      }
      await rig.openRow(t, 'Q-3');
    }
    expect(box, findsOneWidget, reason: 'setup: the question is open');
  }

  Future<void> newLink(WidgetTester t) async {
    final cleared = store.clears;
    rig.repo.statusResult = const Ok<AdminStatus?>(
      AdminStatus(AdminLinkPhase.linked, epoch: 2),
    );
    rig.repo.fetchQueue = [
      [snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: items())],
    ];
    unawaited(rig.container.read(adminPanelsProvider.notifier).refresh());
    await rig.advance(t, const Duration(seconds: 6));
    expect(store.clears, greaterThan(cleared), reason: 'setup: wiped');
  }

  Future<void> letGo(WidgetTester t) async {
    store.release();
    await t.pump();
    await rig.advance(t, const Duration(seconds: 2));
  }

  rig.scene(
    'typed during the first read, locked at once, the read ends while locked: the text is there',
    (tester) async {
      await begin(tester, {'talk:new': 'other'});
      await type(tester);
      await lock(tester);
      await letGo(tester);
      await unlock(tester);
      await toQuestion(tester);
      expect(text(tester), 'New words');
      expect(store.saved['talk:new'], 'other');
    },
  );

  rig.scene(
    'typed during the first read, locked at once, the read ends after the unlock: the text is there',
    (tester) async {
      await begin(tester, {'talk:new': 'other'});
      await type(tester);
      await lock(tester);
      await unlock(tester);
      await letGo(tester);
      await toQuestion(tester);
      expect(text(tester), 'New words');
      expect(store.saved['talk:new'], 'other');
    },
  );

  rig.scene('typed during the first read, then a new link: the text is gone', (
    tester,
  ) async {
    await begin(tester, {'talk:new': 'other'});
    await type(tester);
    await newLink(tester);
    await letGo(tester);
    await toQuestion(tester);
    expect(text(tester), isEmpty);
    expect(store.saveLog.toString(), isNot(contains('New words')));
    expect(store.saved.toString(), isNot(contains('New words')));
  });

  rig.scene(
    'a read that began before a new link does not put the old text back',
    (tester) async {
      await begin(tester, {'q:Q-3': 'old words'});
      await newLink(tester);
      await letGo(tester);
      await toQuestion(tester);
      expect(text(tester), isEmpty);
      expect(store.saved.toString(), isNot(contains('old words')));
    },
  );

  rig.scene(
    'typed after the first read ended, locked at once: the text is there',
    (tester) async {
      await begin(tester, {});
      await letGo(tester);
      await type(tester);
      await lock(tester);
      await unlock(tester);
      await toQuestion(tester);
      expect(text(tester), 'New words');
    },
  );
}

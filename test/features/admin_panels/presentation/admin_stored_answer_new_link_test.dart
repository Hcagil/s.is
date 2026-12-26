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

/// An answer sent over the old link is stored on the phone; its slow read ends after a new link.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();
  setUp(() {
    rig.entry = true;
    rig.useClock();
  });

  List<AdminItem> items() => [
    rig.q('Q-9', topic: 'chat', sub: 's9', at: 1),
    rig.q('Q-8', topic: 'chat', sub: 's8', at: 2),
  ];

  Future<void> frames(WidgetTester t, Duration d) async {
    rig.now = rig.now.add(d);
    await t.pump(d);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<GatedDraftStore> startedWithHeldRead(WidgetTester t) async {
    rig.load(items());
    await rig.open(t, size: size);
    await rig.openRow(t, 'Q-9');
    await rig.pick(t, 'b');
    await rig.tapBack(t);
    await t.tap(find.byKey(const ValueKey('admin-send-sub-chat|s9')));
    await frames(t, const Duration(seconds: 1));
    expect(
      rig.container.read(adminPanelsProvider).sentQuestions,
      contains('Q-9'),
      reason: 'setup: sent, not confirmed',
    );
    // The app is closed and starts again; the first read of the stored answers is slow.
    final store = GatedDraftStore(Map.of(rig.spy.saved))..hold();
    expect(
      store.saved.toString(),
      contains('Q-9'),
      reason: 'setup: stored on the phone',
    );
    await t.pumpWidget(const SizedBox());
    rig.spy = store;
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
    expect(store.loads, greaterThan(0), reason: 'setup: the read runs');
    return store;
  }

  rig.scene(
    'without a new link a stored unconfirmed answer shows as sent when the read ends',
    (WidgetTester t) async {
      final store = await startedWithHeldRead(t);
      store.release();
      await frames(t, const Duration(seconds: 1));
      expect(
        rig.container.read(adminPanelsProvider).sentQuestions,
        contains('Q-9'),
      );
    },
  );

  rig.scene(
    'the read ends after a new link: the old answer of a question with the same number does not show as sent',
    (WidgetTester t) async {
      final store = await startedWithHeldRead(t);
      rig.repo.statusResult = const Ok<AdminStatus?>(
        AdminStatus(AdminLinkPhase.linked, epoch: 2),
      );
      rig.repo.sendEpoch = 2;
      rig.repo.fetchQueue = [
        [snapRow(50, 1, epoch: 2, snapId: 'new', cursor: 3, items: items())],
      ];
      unawaited(rig.container.read(adminPanelsProvider.notifier).refresh());
      await frames(t, const Duration(seconds: 6));
      expect(
        rig.repo.fetchQueue,
        isEmpty,
        reason: 'setup: the new list is read',
      );
      store.release();
      for (final d in const [Duration(seconds: 1), Duration(minutes: 4)]) {
        await frames(t, d);
        expect(
          rig.container.read(adminPanelsProvider).sentQuestions,
          isEmpty,
          reason: 'after $d',
        );
        for (final words in [
          'Sending',
          'Not sent yet',
          'Sent',
          'Sent, not read yet',
        ]) {
          expect(find.text(words), findsNothing, reason: 'after $d');
        }
        expect(
          find.byKey(const ValueKey('admin-answer-retry')),
          findsNothing,
          reason: 'after $d',
        );
      }
      expect(
        find.text('text Q-9'),
        findsOneWidget,
        reason: 'the question is there to be answered',
      );
    },
  );
}

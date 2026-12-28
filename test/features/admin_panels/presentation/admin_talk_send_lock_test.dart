import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import '../../../support/admin_questions_rig.dart';
import '../application/admin_fakes.dart';

/// A slow line: a Talk message waits until [gate] opens.
class _SlowRepo extends FakeAdminRepository {
  final Completer<void> gate = Completer<void>();

  /// The connection breaks before the computer takes the message.
  bool lost = false;

  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final r = await super.send(message);
    if (message['kind'] == 'talk') await gate.future;
    return lost ? const Err(NetworkFailure('x')) : r;
  }
}

/// Tests for sending a Talk message while the app is locked.
/// The tests verify that drafts are correctly handled when the send
/// succeeds or fails, and that no draft is kept in memory while locked.
void main() {
  const size = Size(412, 1600);
  final rig = QRig();

  List<AdminItem> items() => [rig.convItem('c1'), rig.convItem('c2')];

  // Keys used in the UI
  final box = find.byKey(const ValueKey('admin-talk-input'));
  final sendBtn = find.byKey(const ValueKey('admin-talk-send'));
  final back = find.byKey(const ValueKey('admin-talk-back'));
  final tileC1 = find.byKey(const ValueKey('admin-conv-tile-c1'));
  final tileC2 = find.byKey(const ValueKey('admin-conv-tile-c2'));

  /// Returns the texts of all sent Talk messages.
  List<String> talkTexts() => rig.repo.sent
      .where((m) => m['kind'] == 'talk')
      .map((m) => m['text'] as String)
      .toList();

  /// Opens the Talk page, starts typing a message, and leaves the app.
  Future<_SlowRepo> lockWhileSending(WidgetTester t) async {
    rig.entry = true;
    rig.useClock();
    final slow = _SlowRepo();
    rig.repo = slow;
    rig.spy.saved = {'talk:c2': 'other words'};
    rig.rebuild();
    rig.load(items());
    await rig.open(t, size: size);
    await rig.tapTab(t, 'Talk');
    await t.tap(tileC1);
    await t.pumpAndSettle();
    await t.enterText(box, 'to send');
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(
      rig.spy.saved['talk:c1'],
      'to send',
      reason: 'setup: the draft is stored',
    );
    await t.tap(sendBtn);
    await t.pump(const Duration(milliseconds: 100));
    expect(talkTexts(), ['to send'], reason: 'setup: it left');
    rig.toBackground(t);
    await t.pump(const Duration(seconds: 1));
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isFalse,
      reason: 'setup: locked',
    );
    return slow;
  }

  /// Restarts the app and opens the specified conversation.
  Future<void> unlockAndOpen(WidgetTester t, String conv) async {
    rig.loadFresh(items());
    rig.toForeground(t);
    await t.pumpAndSettle();
    expect(
      rig.container.read(adminPanelsProvider).hasSnapshot,
      isTrue,
      reason: 'setup: unlocked again',
    );
    if (back.evaluate().isNotEmpty) {
      await t.tap(back);
      await t.pumpAndSettle();
    }
    final tile = conv == 'c1' ? tileC1 : tileC2;
    await t.tap(tile);
    await t.pumpAndSettle();
  }

  String boxText(WidgetTester t) => t.widget<TextField>(box).controller!.text;

  rig.scene(
    'locked during a send that works: its draft is gone, the other one stays',
    (tester) async {
      final slow = await lockWhileSending(tester);
      slow.gate.complete();
      await tester.pump(const Duration(seconds: 1));
      // The sent text itself is kept as "out:" until the computer confirms it
      // (Q-M-00695); before, nothing of it was kept.
      expect(
        {
          for (final e in rig.spy.saved.entries)
            if (e.key.startsWith('talk:')) e.key: e.value,
        },
        {'talk:c2': 'other words'},
        reason: 'draft of c1 removed, c2 stays',
      );
      final kept = rig.spy.saved.entries.where((e) => e.key.startsWith('out:'));
      expect(
        kept,
        hasLength(1),
        reason: 'the unconfirmed message is kept once',
      );
      expect(kept.single.value, contains('to send'));
      await unlockAndOpen(tester, 'c1');
      expect(boxText(tester), '', reason: 'draft cleared from memory');
      expect(talkTexts(), ['to send'], reason: 'message sent');
    },
  );

  rig.scene('locked during a send that works: no draft is held in memory', (
    tester,
  ) async {
    final slow = await lockWhileSending(tester);
    slow.gate.complete();
    await tester.pump(const Duration(seconds: 1));
    rig.spy.saved = {'talk:c2': 'changed behind'};
    await unlockAndOpen(tester, 'c2');
    expect(
      boxText(tester),
      'changed behind',
      reason: 'draft read from phone again, not from memory',
    );
  });

  rig.scene('locked during a send that fails: the draft stays', (tester) async {
    final slow = await lockWhileSending(tester);
    slow.lost = true;
    slow.gate.complete();
    await tester.pump(const Duration(seconds: 1));
    expect(
      rig.spy.saved['talk:c1'],
      'to send',
      reason: 'draft remains after failure',
    );
    await unlockAndOpen(tester, 'c1');
    expect(boxText(tester), 'to send', reason: 'draft restored');
    expect(talkTexts(), ['to send'], reason: 'not sent again by itself');
  });

  rig.scene('locked during a send that fails: no draft is held in memory', (
    tester,
  ) async {
    final slow = await lockWhileSending(tester);
    slow.lost = true;
    slow.gate.complete();
    await tester.pump(const Duration(seconds: 1));
    rig.spy.saved = {'talk:c2': 'changed behind'};
    await unlockAndOpen(tester, 'c2');
    expect(
      boxText(tester),
      'changed behind',
      reason: 'draft read from phone again, not from memory',
    );
  });
}

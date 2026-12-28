import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_in_chat.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/take_back_host.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

void main() {
  final r = LinksRig();
  setUpAll(loadAppFont);
  setUp(r.setUp);
  final c = MockInChat(r);

  /// The computer has the phone's own line: it comes back as a message.
  Future<void> echo(WidgetTester t, String id) => r.change(
    t,
    items: [
      says(
        'c1',
        id,
        'Approval taken back: Mock-M-00005 version 1',
        from: 'owner',
        at: testNowSeconds + 900,
        seq: 900,
      ),
    ],
  );

  /// The bar lies over the lowest messages, just above the message box, and
  /// covers no button and no box.
  void barOverMessages(WidgetTester t) {
    final bar = t.getRect(undoBar);
    expect(bar.bottom, lessThanOrEqualTo(c.p.boxTop(t) + 0.5));
    // the message list scrolls upwards (the chat title is a scrollable too)
    final list = t.getRect(
      find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
          )
          .hitTestable()
          .first,
    );
    expect(bar.overlaps(list), isTrue, reason: 'it lies over the messages');
    for (final key in [
      'admin-talk-input',
      'admin-talk-send',
      'admin-talk-attach',
      'admin-talk-back',
    ]) {
      if (byK(key).evaluate().isEmpty) continue;
      expect(
        bar.deflate(0.5).overlaps(t.getRect(byK(key))),
        isFalse,
        reason: '$key is free',
      );
    }
  }

  /// The chat c1 at its end: 60 older messages, the card of the mock is the newest.
  Future<void> atEnd(WidgetTester t) async {
    r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
    r.load(
      [
        convOf('c1'),
        for (var i = 0; i < 60; i++)
          says(
            'c1',
            'm$i',
            'line $i',
            at: testNowSeconds - 600 + i,
            seq: 2 + i,
          ),
      ],
      files: [mockFile('f1', 5, '1' * 32, version: 1)],
    );
    await r.open(t, size: const Size(411, 891));
    await r.talk(t, 'c1');
    expect(
      c.card('f1').hitTestable(),
      findsOneWidget,
      reason: 'setup: the card is the newest',
    );
  }

  void scene(String name, Future<void> Function(WidgetTester) body) =>
      linksScene(r, name, semantics: false, body);

  scene(
    'points 1 and 2: scrolled up: Approve, then Undo from the bar: nothing read moves, the bar lies over the messages',
    (t) async {
      c.load();
      await c.toCard(t);
      final before = c.places(t);
      await r.tapKey(t, 'admin-mock-row-f1');
      await r.tapKey(t, 'admin-preview-approve');
      expect(barSays('Approved'), findsOneWidget);
      barOverMessages(t);
      c.samePlaces(t, before);
      await r.tapKey(t, 'admin-mock-undo');
      c.samePlaces(t, before);
      expect(c.mark('f1'), findsNothing);
      await echo(t, 'e1');
      c.samePlaces(t, before);
      await r.go(t, 160);
      expect(undoBar, findsNothing);
      c.samePlaces(t, before);
    },
  );

  scene(
    'point 3: scrolled up: Take back in the mock opened from its card: nothing read moves',
    (t) async {
      r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
      c.load();
      await c.toCard(t);
      await r.change(
        t,
        items: [
          dashItem(
            approved: [
              {'n': 5, 'v': 1},
            ],
          ),
        ],
      );
      expect(c.mark('f1'), findsOneWidget, reason: 'setup');
      final before = c.places(t);
      await r.tapKey(t, 'admin-mock-row-f1');
      await r.tapKey(t, 'admin-preview-approved');
      await r.tapKey(t, 'admin-mock-take-back');
      await c.closeBy(t, 'Close');
      expect(c.mark('f1'), findsNothing);
      c.samePlaces(t, before);
      await echo(t, 'e1');
      c.samePlaces(t, before);
    },
  );

  scene(
    'points 2 and 5: at the end of the chat: Undo moves nothing, its line is followed when it comes',
    (t) async {
      await atEnd(t);
      final before = c.places(t);
      await r.tapKey(t, 'admin-mock-row-f1');
      await r.tapKey(t, 'admin-preview-approve');
      expect(undoBar, findsOneWidget);
      barOverMessages(t);
      c.samePlaces(t, before);
      await r.tapKey(t, 'admin-mock-undo');
      expect(find.text('Sending'), findsNothing);
      c.samePlaces(t, before);
      await echo(t, 'e1');
      expect(c.p.wholly(t, 'e1'), isTrue, reason: 'the new line is followed');
      expect(c.p.ids(t).last, 'e1');
    },
  );

  scene('point 1: Back to the Talk list ends the bar', (t) async {
    c.load();
    await c.toCard(t);
    await r.tapKey(t, 'admin-mock-row-f1');
    await r.tapKey(t, 'admin-preview-approve');
    expect(undoBar, findsOneWidget);
    await r.tapKey(t, 'admin-talk-back');
    expect(
      byK('admin-conv-tile-c1'),
      findsOneWidget,
      reason: 'setup: the list',
    );
    expect(undoBar, findsNothing);
  });

  scene(
    'point 7: Undo fails in the chat: the bar says so, the card stays Approved, nothing moves',
    (t) async {
      c.load();
      await c.toCard(t);
      final before = c.places(t);
      await r.tapKey(t, 'admin-mock-row-f1');
      await r.tapKey(t, 'admin-preview-approve');
      r.q.repo.sendResult = const Err(NetworkFailure('x'));
      await r.tapKey(t, 'admin-mock-undo');
      expect(barSays('Not sent. The approval still counts.'), findsOneWidget);
      expect(retryButton, findsOneWidget);
      expect(c.mark('f1'), findsOneWidget);
      c.samePlaces(t, before);
      barOverMessages(t);
    },
  );

  scene(
    'point 7: he left the chat while Undo was being sent: the failure is shown on the Talk list, Try again works there',
    (t) async {
      c.load();
      await c.toCard(t);
      await r.tapKey(t, 'admin-mock-row-f1');
      await r.tapKey(t, 'admin-preview-approve');
      final hold = Completer<void>();
      r.q.repo.slowSend = hold;
      r.q.repo.sendResult = const Err(NetworkFailure('x'));
      await r.tapKey(t, 'admin-mock-undo');
      await r.tapKey(t, 'admin-talk-back');
      expect(
        byK('admin-conv-tile-c1'),
        findsOneWidget,
        reason: 'setup: the list',
      );
      hold.complete();
      r.q.repo.slowSend = null;
      await r.go(t);
      expect(barSays('Not sent. The approval still counts.'), findsOneWidget);
      r.q.repo.sendResult = null;
      await r.tapKey(t, 'admin-mock-retry');
      expect([
        for (final m in r.q.repo.sent)
          if ('${m['text']}'.startsWith('Approval')) m['text'],
      ], hasLength(2));
      expect(barSays('Not sent. The approval still counts.'), findsNothing);
    },
  );
}

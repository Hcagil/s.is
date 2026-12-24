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
    final list = t.getRect(find.byType(Scrollable).hitTestable().first);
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

  final closeButton = byK('admin-mock-undo-close');

  scene('at the end of the chat: the X frees Open mock and no row moves', (
    t,
  ) async {
    await atEnd(t);
    final before = c.places(t);
    await r.tapKey(t, 'admin-mock-row-f1');
    await r.tapKey(t, 'admin-preview-approve');
    expect(undoBar, findsOneWidget);
    final open = byK('admin-mock-row-f1');
    // setup: the bar lies over the card
    expect(
      t.getRect(undoBar).overlaps(t.getRect(open)),
      isTrue,
      reason: 'setup: the bar lies over the card',
    );
    final sent = r.q.repo.sent.length;
    expect(closeButton, findsOneWidget);
    await r.tapKey(t, 'admin-mock-undo-close');
    expect(undoBar, findsNothing);
    c.samePlaces(t, before);
    expect(r.q.repo.sent.length, sent);
    expect(c.mark('f1'), findsOneWidget);
    await t.tap(open);
    await r.go(t);
    expect(c.page, findsWidgets, reason: 'the mock opened');
  });

  scene('the phone back button in the chat ends the bar', (t) async {
    c.load();
    await c.toCard(t);
    await r.tapKey(t, 'admin-mock-row-f1');
    await r.tapKey(t, 'admin-preview-approve');
    expect(undoBar, findsOneWidget);
    final sent = r.q.repo.sent.length;
    await r.back(t);
    expect(
      byK('admin-conv-tile-c1'),
      findsOneWidget,
      reason: 'setup: the list',
    );
    expect(undoBar, findsNothing);
    expect(r.q.repo.sent.length, sent);
    expect(t.takeException(), isNull);
  });
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../application/admin_fakes.dart' show snapRow;

const ask = 'Q-M-00001';
const done = 'Q-M-00002';
const write = 'Q-M-00003';

final r = LinksRig();

List<AdminItem> oldItems() => [
  dashItem(),
  convOf('c1', topic: 'Old topic'),
  says('c1', 'm1', 'Old words $ask $done $write Mock-M-00005'),
  r.q.q(ask, conv: 'c1', question: 'old question one'),
  r.q.q(
    write,
    conv: 'c1',
    question: 'old question three',
    kind: 'text',
    answers: const [],
  ),
  decided(done, question: 'old question two', answer: 'old answer', conv: 'c1'),
];

List<AdminItem> newItems() => [
  dashItem(),
  convOf('c1', topic: 'New topic'),
  says('c1', 'n1', 'New words'),
  r.q.q(ask, conv: 'c1', question: 'new question one'),
  r.q.q(
    write,
    conv: 'c1',
    question: 'new question three',
    kind: 'text',
    answers: const [],
  ),
];

Future<void> toTalk(WidgetTester t) async {
  // The list has a box of its own; only an open conversation has the back button.
  if (byK('admin-talk-back').evaluate().isEmpty) {
    await r.q.tapTab(t, 'Talk');
    await r.tapKey(t, 'admin-conv-tile-c1');
  }
}

bool unlocked() => r.q.container.read(adminPanelsProvider).hasSnapshot;

int talks() => r.sentKinds.where((k) => k == 'talk').length;

Future<void> fill(WidgetTester t) async {
  r.transfer.receiveResult = const Ok('/tmp/in/a.zip');
  r.load(
    oldItems().skip(1).toList(),
    files: [mockFile('f1', 5, '1' * 32, version: 1, name: 'Old mock')],
  );
  await r.open(t, size: const Size(411, 1200));
  await r.talk(t, 'c1');
  await r.type(t, 'old sent words');
  await t.pump(const Duration(milliseconds: 700));
  await r.tapKey(t, 'admin-talk-send');
  await r.q.advance(t, const Duration(minutes: 4));
  expect(
    byK('admin-answer-retry'),
    findsOneWidget,
    reason: 'setup: Send again is offered',
  );
  await r.tapLink(t, ask, within: 'admin-msg-m1');
  await r.q.pick(t, 'b');
  await r.tapKey(t, 'admin-questions-back');
  await r.tapLink(t, write, within: 'admin-msg-m1');
  await t.enterText(byK('admin-question-text-$write'), 'old half answer');
  await t.pump(const Duration(seconds: 1));
  await r.tapKey(t, 'admin-questions-back');
  await r.type(t, 'old typed words');
  await t.pump(const Duration(seconds: 1));

  final stored = r.q.spy.saved.toString();
  expect(stored, contains('old typed words'), reason: 'setup: stored');
  expect(stored, contains('old half answer'), reason: 'setup: stored');
  expect(stored, contains(ask), reason: 'setup: the choice is stored');
}

typedef Above = ({Future<void> Function(WidgetTester) show, Finder mark});

final pages = <String, Above>{
  'the open question': (
    show: (t) => r.tapLink(t, ask, within: 'admin-msg-m1'),
    mark: find.text('old question one'),
  ),
  'the read-only question': (
    show: (t) => r.tapLink(t, done, within: 'admin-msg-m1'),
    mark: find.text('old answer'),
  ),
  'the conversation opened from a question': (
    show: (t) async {
      await r.tapLink(t, done, within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-question-conv-$done');
    },
    mark: byK('admin-talk-input'),
  ),
  'the mock viewer with its half sheet': (
    show: (t) async {
      await r.tapLink(t, 'Mock-M-00005', within: 'admin-msg-m1');
      await r.tapKey(t, 'admin-preview-chat');
    },
    mark: find.text('mock view'),
  ),
};

Future<void> showPage(WidgetTester t, Above page) async {
  await fill(t);
  await page.show(t);
  expect(page.mark, findsWidgets, reason: 'setup: the page is open');
  expect(
    byK('admin-bottom-bar').hitTestable(),
    findsNothing,
    reason: 'setup: it lies above the panels',
  );
}

/// No page lies above the panels and nothing old can be read, also not on a page behind.
void closed(WidgetTester t) {
  expect(byK('admin-questions-back'), findsNothing);
  expect(byK('admin-preview-chat'), findsNothing);
  expect(find.text('mock view', skipOffstage: false), findsNothing);
  expect(
    find.textContaining(
      RegExp('[Oo]ld '),
      findRichText: true,
      skipOffstage: false,
    ),
    findsNothing,
  );
}

void nothingKept(WidgetTester t) {
  expect(r.q.spy.saved.toString(), isNot(contains('old ')));
  expect(r.q.spy.saved.toString(), isNot(contains(ask)));
  expect(r.q.container.read(adminPanelsProvider).answers, isEmpty);
  expect(talks(), 1, reason: 'nothing old is sent again');
  expect(r.q.repo.sent.where((m) => m.containsKey('answer')), isEmpty);
  expect(t.takeException(), isNull);
}

void main() {
  setUp(r.setUp);

  for (final MapEntry(key: name, value: page) in pages.entries) {
    linksScene(
      r,
      'a new link closes $name; typed text, choices and "Send again" are gone',
      semantics: false,
      (t) async {
        await showPage(t, page);
        r.q.repo.statusResult = const Ok<AdminStatus?>(
          AdminStatus(AdminLinkPhase.linked, epoch: 2),
        );
        r.q.repo.sendEpoch = 2;
        r.q.repo.fetchQueue = [
          [
            snapRow(
              50,
              1,
              epoch: 2,
              snapId: 'new',
              cursor: 3,
              items: newItems(),
            ),
          ],
        ];
        await r.q.container.read(adminPanelsProvider.notifier).refresh();
        await r.q.advance(t, const Duration(seconds: 6));
        await r.go(t);
        expect(
          r.q.repo.fetchQueue,
          isEmpty,
          reason: 'setup: the new list is read',
        );
        closed(t);
        expect(
          byK('admin-bottom-bar').hitTestable(),
          findsOneWidget,
          reason: 'back on the panels',
        );
        await toTalk(t);
        expect(r.box(t), isEmpty);
        expect(byK('admin-answer-retry'), findsNothing);
        expect(find.text('New words'), findsOneWidget);
        await r.q.tapTab(t, 'Questions');
        expect(byK('admin-question-saved-$ask'), findsNothing);
        await t.tap(find.text('new question three'));
        await r.go(t);
        expect(
          t
              .widget<TextField>(byK('admin-question-text-$write'))
              .controller!
              .text,
          isEmpty,
        );
        nothingKept(t);
      },
    );
  }

  for (final MapEntry(key: name, value: page) in pages.entries) {
    linksScene(
      r,
      'not the owner any more closes $name; typed text, choices and "Send again" are gone',
      semantics: false,
      (t) async {
        await showPage(t, page);
        r.q.repo.statusResult = const Ok<AdminStatus?>(null);
        await r.q.container.read(adminPanelsProvider.notifier).refresh();
        await r.q.advance(t, const Duration(seconds: 6));
        await r.go(t);
        closed(t);
        for (var i = 0; i < 3; i++) {
          await r.back(t);
          closed(t);
        }
        nothingKept(t);
      },
    );
  }

  for (final MapEntry(key: name, value: page) in pages.entries) {
    linksScene(
      r,
      'a plain lock closes $name; typed text and choices are back after the unlock',
      semantics: false,
      (t) async {
        await showPage(t, page);
        r.q.toBackground(t);
        r.q.now = r.q.now.add(const Duration(minutes: 3));
        await t.pump(const Duration(minutes: 3));
        expect(unlocked(), isFalse, reason: 'setup: locked');
        final hold = Completer<AdminUnlockResult>();
        r.q.unlock.hold = hold;
        r.q.loadFresh(oldItems());
        r.q.toForeground(t);
        await r.go(t);
        expect(r.q.unlock.calls, 2, reason: 'setup: the phone asks to unlock');
        closed(t);
        hold.complete(AdminUnlockResult.ok);
        r.q.unlock.hold = null;
        await r.go(t, 30);
        expect(unlocked(), isTrue, reason: 'setup: unlocked');
        expect(byK('admin-questions-back'), findsNothing);
        expect(find.text('mock view', skipOffstage: false), findsNothing);
        expect(byK('admin-bottom-bar').hitTestable(), findsOneWidget);
        await toTalk(t);
        expect(r.box(t), 'old typed words');
        await r.q.tapTab(t, 'Questions');
        expect(byK('admin-question-saved-$ask'), findsOneWidget);
        await t.tap(find.text('old question three'));
        await r.go(t);
        expect(
          t
              .widget<TextField>(byK('admin-question-text-$write'))
              .controller!
              .text,
          'old half answer',
        );
        expect(t.takeException(), isNull);
      },
    );
  }
}

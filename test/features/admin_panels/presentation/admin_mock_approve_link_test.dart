import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';

import '../../../support/mock_in_chat.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../application/admin_fakes.dart';

const mock = 'Mock-M-00005';

/// A computer that takes its time with one message.
class SlowRepo extends FakeAdminRepository {
  Completer<void>? hold;
  @override
  Future<Result<AdminSentRef?>> send(Map<String, Object?> message) async {
    final h = hold;
    if (h != null) await h.future;
    return super.send(message);
  }
}

void main() {
  final r = LinksRig();
  setUpAll(loadAppFont);
  setUp(r.setUp);
  final c = MockInChat(r);

  /// The question page, its Talk line, then the mock by the link in that chat.
  Future<Map<String, double>> fromQuestion(WidgetTester t) async {
    c.load(
      texts: {31: 'look at $mock', 32: 'decide Q-M-00001'},
      question: 'Which one?',
    );
    await r.open(t);
    await t.tap(find.text('Which one?'));
    await r.go(t);
    await r.tapKey(t, 'admin-question-conv-Q-M-00001');
    r.q.now = r.q.now.add(const Duration(minutes: 5));
    await r.go(t, 60);
    final before = c.places(t);
    expect(
      before.keys,
      contains('m31'),
      reason: 'setup: the link is on the screen',
    );
    await r.tapLink(t, mock, within: 'admin-msg-m31');
    expect(c.viewer, findsOneWidget, reason: 'setup: the mock is open');
    return before;
  }

  /// One Back from the chat leads to the question page it was opened from.
  Future<void> backToQuestion(WidgetTester t) async {
    await r.back(t);
    expect(byK('admin-questions-back'), findsOneWidget);
    expect(find.text('Which one?'), findsOneWidget);
  }

  /// Opens the mock by the link in message m31, just below its card.
  Future<Map<String, double>> fromText(WidgetTester t) async {
    c.load(texts: {31: 'look at $mock'});
    await c.toCard(t);
    final before = c.places(t);
    expect(
      before.keys,
      containsAll(['card', 'm31']),
      reason: 'setup: card and link on the screen',
    );
    await r.tapLink(t, mock, within: 'admin-msg-m31');
    expect(c.viewer, findsOneWidget, reason: 'setup: the mock is open');
    return before;
  }

  linksScene(
    r,
    'point 4b: Approve after a link in a text: back at the same place, the card on the screen changes',
    semantics: false,
    (t) async {
      final before = await fromText(t);
      await t.tap(byK('admin-preview-approve'));
      expect(
        await c.untilClosed(t),
        isTrue,
        reason: 'the mock closes by itself',
      );
      for (var i = 0; i < 60; i++) {
        await c.step(t);
        c.noJump(t, before);
      }
      expect(c.mark('f1'), findsOneWidget);
      expect(c.markNow(t, 'f1')?.$1, 1);
      expect(byK('admin-panel-5'), findsNothing);
    },
  );

  linksScene(
    r,
    'point 4b: the card is not on the screen: the list does not move to find it',
    semantics: false,
    (t) async {
      c.load(texts: {5: 'look at $mock'});
      await r.open(t);
      await r.talk(t, 'c1');
      await c.p.dragTo(t, 'm5', 300);
      r.q.now = r.q.now.add(const Duration(minutes: 5));
      final before = c.places(t);
      expect(before.keys, isNot(contains('card')), reason: 'setup');
      await r.tapLink(t, mock, within: 'admin-msg-m5');
      await t.tap(byK('admin-preview-approve'));
      expect(await c.untilClosed(t), isTrue);
      for (var i = 0; i < 60; i++) {
        await c.step(t);
        c.noJump(t, before);
      }
      expect(c.approvals, hasLength(1));
    },
  );

  linksScene(
    r,
    'point 4b: Approve after a link in the chat opened from a question page: back in that chat, Back leads to the question',
    semantics: false,
    (t) async {
      final before = await fromQuestion(t);
      await t.tap(byK('admin-preview-approve'));
      expect(
        await c.untilClosed(t),
        isTrue,
        reason: 'the mock closes by itself',
      );
      await r.go(t, 40);
      c.noJump(t, before);
      expect(c.approvals, hasLength(1));
      expect(byK('admin-panel-5'), findsNothing);
      expect(t.takeException(), isNull);
      await backToQuestion(t);
    },
  );

  for (final how in ['Close', 'the phone back']) {
    linksScene(
      r,
      'Q-M-00718: $how in the chat opened from a question page: the same place, nothing approved',
      semantics: false,
      (t) async {
        final before = await fromQuestion(t);
        await c.closeBy(t, how);
        c.samePlaces(t, before);
        expect(c.mark('f1'), findsNothing);
        expect(c.approvals, isEmpty);
        await backToQuestion(t);
      },
    );

    linksScene(
      r,
      'Q-M-00718: $how after a link in a text: the same place, nothing approved',
      semantics: false,
      (t) async {
        final before = await fromText(t);
        await c.closeBy(t, how);
        c.samePlaces(t, before);
        expect(c.mark('f1'), findsNothing);
        expect(c.approvals, isEmpty);
      },
    );

    linksScene(
      r,
      'point 9: $how while Approve is still being sent: only the mock closes, never the chat under it',
      semantics: false,
      (t) async {
        final slow = SlowRepo();
        r.q.repo = slow;
        r.q.rebuild();
        final before = await fromText(t);
        slow.hold = Completer<void>();
        await t.tap(byK('admin-preview-approve'));
        await c.step(t);
        await c.closeBy(t, how);
        slow.hold!.complete();
        await r.go(t, 40);
        expect(c.approvals, hasLength(1));
        expect(
          byK('admin-talk-input'),
          findsOneWidget,
          reason: 'the chat is still open',
        );
        c.noJump(t, before);
        expect(t.takeException(), isNull);
      },
    );
  }

  linksScene(
    r,
    'a replaced card: it opens the newest version, Approve closes it and the chat has not moved',
    semantics: false,
    (t) async {
      c.load();
      await r.open(t);
      await r.talk(t, 'c1');
      r.q.now = r.q.now.add(const Duration(minutes: 5));
      await r.change(
        t,
        files: [mockFile('f2', 5, '2' * 32, version: 2)],
        localPath: '/tmp/in/b.zip',
      );
      await r.go(t, 40);
      final old = find.text('Replaced by a newer version');
      expect(
        old,
        findsOneWidget,
        reason: 'setup: the old card is on the screen',
      );
      final y = t.getTopLeft(old).dy;
      await t.tap(old);
      await r.go(t);
      expect(r.opened, ['/tmp/in/b.zip']);
      await t.tap(byK('admin-preview-approve'));
      expect(
        await c.untilClosed(t),
        isTrue,
        reason: 'the mock closes by itself',
      );
      for (var i = 0; i < 60; i++) {
        await c.step(t);
        expect(old, findsOneWidget);
        expect(
          (t.getTopLeft(old).dy - y).abs(),
          lessThan(50),
          reason: 'the chat did not jump',
        );
      }
      expect(c.approvals, ['Approved: Mock-M-00005 version 2']);
      expect(byK('admin-talk-input'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}

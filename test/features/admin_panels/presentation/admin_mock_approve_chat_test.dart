import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';

import '../../../support/l10n.dart';
import '../../../support/shown_ids.dart' as ids;
import '../../../support/mock_in_chat.dart';
import '../../../support/mock_leave_frames.dart' show noAnimations;
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';

void main() {
  final r = LinksRig();
  setUpAll(loadAppFont);
  setUp(r.setUp);
  final c = MockInChat(r);

  /// The card in view in the middle of the long chat; opens the mock from it. Returns every place before.
  Future<Map<String, double>> fromCard(WidgetTester t) async {
    c.load();
    await c.toCard(t);
    final before = c.places(t);
    expect(
      before.length,
      greaterThan(5),
      reason: 'setup: a full screen of messages',
    );
    expect(before.keys, isNot(contains('m59')), reason: 'setup: scrolled up');
    expect(c.mark('f1'), findsNothing, reason: 'setup: not approved');
    await r.tapKey(t, 'admin-mock-row-f1');
    expect(c.viewer, findsOneWidget, reason: 'setup: the mock is open');
    return before;
  }

  linksScene(
    r,
    'point 4a: Approve from a chat card: the mock closes, the scrolled-up chat does not jump, the card fades to Approved',
    semantics: false,
    (t) async {
      final before = await fromCard(t);
      await t.tap(byK('admin-preview-approve'));
      expect(
        await c.untilClosed(t),
        isTrue,
        reason: 'the mock closes by itself',
      );
      expect(c.approvals, ['Approved: Mock-M-00005 version 1']);
      final looks = [c.markNow(t, 'f1')];
      c.noJump(t, before);
      for (var i = 0; i < 60; i++) {
        await c.step(t);
        looks.add(c.markNow(t, 'f1'));
        c.noJump(t, before);
      }
      final first = looks.first;
      expect(
        first == null || first.$1 < 1,
        isTrue,
        reason: 'the change is still to come when the chat is back',
      );
      expect(
        looks.toSet().length,
        greaterThan(3),
        reason: 'it changes step by step',
      );
      expect(looks.last?.$1, 1, reason: 'Approved is fully there');
      expect(c.mark('f1'), findsOneWidget);
      expect(byK('admin-panel-5'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  linksScene(
    r,
    'point 5: with "remove animations" the chat card says Approved as soon as the mock is closed',
    semantics: false,
    (t) async {
      noAnimations(t);
      final before = await fromCard(t);
      await t.tap(byK('admin-preview-approve'));
      expect(await c.untilClosed(t), isTrue);
      await c.step(t);
      final looks = [c.markNow(t, 'f1')];
      for (var i = 0; i < 30; i++) {
        await c.step(t);
        looks.add(c.markNow(t, 'f1'));
      }
      expect(looks.toSet(), hasLength(1), reason: 'no movement');
      expect(looks.first?.$1, 1);
      c.noJump(t, before);
    },
  );

  linksScene(
    r,
    'point 2: sending fails: the mock stays open with the notice, the card does not change',
    semantics: false,
    (t) async {
      final before = await fromCard(t);
      r.q.repo.sendResult = const Err(NetworkFailure('x'));
      await t.tap(byK('admin-preview-approve'));
      await r.go(t, 40);
      expect(c.viewer, findsOneWidget);
      expect(find.text(l10nEn.adminMockApproveNotSent), findsOneWidget);
      expect(byK('admin-preview-approve'), findsOneWidget);
      await c.closeBy(t, 'Close');
      expect(c.mark('f1'), findsNothing);
      c.samePlaces(t, before);
    },
  );

  for (final how in ['Close', 'the phone back']) {
    linksScene(
      r,
      'Q-M-00718: $how from a chat card: the same place in the same chat, no Approved',
      semantics: false,
      (t) async {
        final before = await fromCard(t);
        await c.closeBy(t, how);
        c.samePlaces(t, before);
        expect(c.mark('f1'), findsNothing);
        expect(c.approvals, isEmpty);
        expect(byK('admin-talk-input'), findsOneWidget);
        expect(byK('admin-panel-5'), findsNothing);
      },
    );
  }

  linksScene(
    r,
    'point 9: two quick taps from a chat card: one approval, the chat stays open',
    semantics: false,
    (t) async {
      final before = await fromCard(t);
      final spot = t.getCenter(byK('admin-preview-approve'));
      await t.tapAt(spot);
      await t.tapAt(spot);
      await r.go(t, 40);
      expect(c.approvals, hasLength(1));
      expect(c.viewer, findsNothing);
      expect(byK('admin-talk-input'), findsOneWidget);
      c.noJump(t, before);
    },
  );

  linksScene(
    r,
    'point 4c: approved from a chat, the Mock tab opened later has it under Approved, without a late movement',
    semantics: false,
    (t) async {
      await fromCard(t);
      await t.tap(byK('admin-preview-approve'));
      expect(await c.untilClosed(t), isTrue);
      await r.go(t, 40);
      await r.back(t);
      await c.openMockTab(t);
      await r.go(t, 5);
      await r.tapKey(t, 'admin-mock-filter-open');
      for (var i = 0; i < 40; i++) {
        await c.step(t);
        expect(byK('admin-mock-f1'), findsNothing, reason: 'no late movement');
      }
      expect(find.text(ids.toCheck(0)), findsOneWidget);
      await r.tapKey(t, 'admin-mock-filter-approved');
      expect(byK('admin-mock-f1'), findsOneWidget);
    },
  );

  linksScene(
    r,
    'point 4a: his own Approved line comes back from the computer: the scrolled-up chat does not go to its end',
    semantics: false,
    (t) async {
      final before = await fromCard(t);
      await t.tap(byK('admin-preview-approve'));
      expect(await c.untilClosed(t), isTrue);
      await r.go(t, 40);
      final n = r.q.nextRow++;
      r.q.repo.fetchQueue = [
        [
          deltaRow(
            n,
            n,
            cursor: 10 + n,
            items: [
              says(
                'c1',
                'm99',
                'Approved: Mock-M-00005 version 1',
                from: 'owner',
                at: testNowSeconds + 300,
                seq: 900,
              ),
            ],
            results: [okResult(1, 1)],
          ),
        ],
      ];
      await r.q.container.read(adminPanelsProvider.notifier).refresh();
      await r.go(t, 40);
      final now = c.places(t);
      expect(now.keys, isNot(contains('m99')), reason: 'not at the end');
      expect(now.keys, contains('card'), reason: 'the card is still in view');
      expect((now['card']! - before['card']!).abs(), lessThan(60));
      await c.p.dragTo(t, 'm99', -400);
    },
  );
}

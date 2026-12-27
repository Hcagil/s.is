import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';
import 'admin_mock_take_back_real_repo_test.dart' show RealRepoScene;

final notSentText = find.text('Not sent');
final resendText = find.text('Resend');

void refuse(RealRepoScene s) =>
    s.rig.cloudHttp.refusing['admin_view_send'] = (403, '42501');

Future<void> until(
  WidgetTester t,
  RealRepoScene s,
  String what,
  bool Function() done,
) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await s.h.go(t, 1);
  }
  expect(done(), isTrue, reason: what);
}

void main() {
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(RustLib.dispose);

  testWidgets(
    'look 25: Approve refused by the server: To check, Not sent, Resend; Resend once approves it',
    (WidgetTester t) async {
      final s = RealRepoScene();
      await s.start(t);
      final h = s.h;
      refuse(s);
      await h.approve(t, 'f1');
      await until(
        t,
        s,
        'the row says Not sent',
        () => notSentText.evaluate().length == 1,
      );
      expect(resendText, findsOneWidget);
      await h.expectLists(t, open: ['f1', 'f2'], approved: []);
      final sends = s.rig.cloudHttp.count('admin_view_send');
      s.rig.cloudHttp.refusing.clear();
      await h.press(t, resendText);
      await until(t, s, 'Not sent goes', () => notSentText.evaluate().isEmpty);
      expect(
        s.rig.cloudHttp.count('admin_view_send'),
        sends + 1,
        reason: 'sent once more',
      );
      await h.expectLists(t, open: ['f2'], approved: ['f1']);
      await h.close(t);
    },
  );

  testWidgets(
    'look 38: Take back refused by the server: Approved, Not sent, Resend; Resend once takes it back',
    (WidgetTester t) async {
      final s = RealRepoScene();
      await s.start(t);
      final h = s.h;
      await s.dashboard(t, {
        'mock_approved': listed([(5, 3)]),
      });
      refuse(s);
      await h.takeBack(t, 'f1');
      await until(
        t,
        s,
        'the row says Not sent',
        () => notSentText.evaluate().length == 1,
      );
      expect(
        mockRow('f1'),
        findsOneWidget,
        reason: 'still in the Approved list',
      );
      expect(resendText, findsOneWidget);
      final sends = s.rig.cloudHttp.count('admin_view_send');
      s.rig.cloudHttp.refusing.clear();
      await h.press(t, resendText);
      await until(t, s, 'Not sent goes', () => notSentText.evaluate().isEmpty);
      expect(
        s.rig.cloudHttp.count('admin_view_send'),
        sends + 1,
        reason: 'sent once more',
      );
      await h.expectLists(t, open: ['f1', 'f2'], approved: []);
      await h.close(t);
    },
  );

  testWidgets(
    'a busy server (500) waits: the take-back is not refused and goes by itself',
    (WidgetTester t) async {
      final s = RealRepoScene();
      await s.start(t);
      final h = s.h;
      await s.dashboard(t, {
        'mock_approved': listed([(5, 3)]),
      });
      s.rig.cloudHttp.failing.add('admin_view_send');
      final before = s.rig.cloudHttp.count('admin_view_send');
      await h.takeBack(t, 'f1');
      await until(
        t,
        s,
        'it was tried',
        () => s.rig.cloudHttp.count('admin_view_send') > before,
      );
      await h.go(t, 40);
      expect(notSentText, findsNothing, reason: 'a busy server is no refusal');
      expect(resendText, findsNothing);
      s.rig.cloudHttp.failing.clear();
      final tried = s.rig.cloudHttp.count('admin_view_send');
      for (
        var i = 0;
        i < 40 && s.rig.cloudHttp.count('admin_view_send') == tried;
        i++
      ) {
        await t.pump(const Duration(seconds: 5));
        await h.go(t, 2);
      }
      expect(
        s.rig.cloudHttp.count('admin_view_send'),
        tried + 1,
        reason: 'sent by itself, once',
      );
      await h.expectLists(t, open: ['f1', 'f2'], approved: []);
      await h.close(t);
    },
  );

  for (final way in ['the Talk list', 'To check']) {
    testWidgets(
      'Take back refused, he is on $way: the bar says it with Try again',
      (WidgetTester t) async {
        final s = RealRepoScene();
        await s.start(t);
        final h = s.h;
        await s.dashboard(t, {
          'mock_approved': listed([(5, 3)]),
        });
        refuse(s);
        s.rig.cloudHttp.slow['admin_view_send'] = const Duration(seconds: 15);
        await h.takeBack(t, 'f1');
        if (way == 'To check') {
          await h.press(t, toCheck);
        } else {
          await h.openTab(t, 'Talk');
        }
        // The refusal comes only now: he has left the row.
        expect(notSentText, findsNothing, reason: 'setup: no answer yet');
        for (var i = 0; i < 40 && undoBar.evaluate().isEmpty; i++) {
          await t.pump(const Duration(milliseconds: 500));
          await h.go(t, 1);
        }
        await until(
          t,
          s,
          'the bar',
          () =>
              undoBar.evaluate().isNotEmpty &&
              barSays('Not sent. The approval still counts.')
                  .evaluate()
                  .isNotEmpty,
        );
        expect(retryButton, findsOneWidget);
        s.rig.cloudHttp.slow.clear();
        // The bar's own time and the slow answers end.
        for (var i = 0; i < 40; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        await h.close(t);
      },
    );
  }
}

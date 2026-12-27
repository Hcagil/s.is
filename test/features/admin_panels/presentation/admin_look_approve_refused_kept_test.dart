import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/mock_list_host.dart';
import 'admin_look_mock_refused_real_repo_test.dart'
    show refuse, resendText, until, notSentText;
import 'admin_mock_take_back_real_repo_test.dart' show RealRepoScene;

void main() {
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(RustLib.dispose);
  List<Map<String, dynamic>> tries() => LinkRustApi.current.sealed
      .where((m) => '${m['text']}'.startsWith('Approved:'))
      .toList();

  void refusedRow() {
    expect(notSentText, findsOneWidget);
    expect(
      find.text("You don't have permission to do that."),
      findsOneWidget,
      reason: 'the reason is named',
    );
    expect(resendText, findsOneWidget);
  }

  for (final way in ['after a lock', 'after a restart']) {
    testWidgets(
      'look 25: a refused Approve is still Not sent $way, with the reason; Resend sends it once',
      (WidgetTester t) async {
        var s = RealRepoScene();
        await s.start(t);
        refuse(s);
        await s.h.approve(t, 'f1');
        await until(
          t,
          s,
          'the row says Not sent',
          () => notSentText.evaluate().length == 1,
        );
        refusedRow();
        final before = tries().length;
        if (way == 'after a lock') {
          await s.h.away(t, const Duration(minutes: 1));
          expect(s.h.unlocked, isFalse, reason: 'setup: locked');
          await s.h.back(t);
          await until(t, s, 'setup: unlocked', () => s.h.unlocked);
        } else {
          await s.h.close(t);
          s = RealRepoScene(before: s);
          await s.start(t);
        }
        if (mockRow('f1').evaluate().isEmpty) await s.h.openTab(t, 'Mock');
        await until(
          t,
          s,
          'still Not sent',
          () => notSentText.evaluate().length == 1,
        );
        refusedRow();
        await s.h.expectLists(t, open: ['f1', 'f2'], approved: []);
        expect(tries(), hasLength(before), reason: 'not sent again by itself');
        s.rig.cloudHttp.refusing.clear();
        await s.h.press(t, resendText);
        await until(
          t,
          s,
          'Not sent goes',
          () => notSentText.evaluate().isEmpty,
        );
        expect(tries(), hasLength(before + 1), reason: 'sent once more');
        expect(
          {for (final x in tries()) x['answer_id']},
          hasLength(1),
          reason: 'the same id',
        );
        await s.h.expectLists(t, open: ['f2'], approved: ['f1']);
        await s.h.close(t);
      },
    );
  }
}

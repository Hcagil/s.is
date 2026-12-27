import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart';
import 'admin_look_mock_refused_real_repo_test.dart'
    show notSentText, refuse, resendText, until;
import 'admin_mock_take_back_real_repo_test.dart' show RealRepoScene;

const words = 'my own words';
const reasonText = "You don't have permission to do that.";

Finder said() => find.textContaining(words, findRichText: true);

List<Map<String, dynamic>> sealedWith(String key) =>
    LinkRustApi.current.sealed.where((m) => m.containsKey(key)).toList();

Future<RealRepoScene> openChat(WidgetTester t) async {
  final s = RealRepoScene();
  await s.start(t);
  await s.h.openTab(t, 'Talk');
  await s.h.tap(t, 'admin-conv-tile-c1');
  await s.h.go(t);
  return s;
}

List<Map<String, dynamic>> talks() =>
    LinkRustApi.current.sealed.where((m) => m['text'] == words).toList();

Future<void> notSentLine(WidgetTester t, RealRepoScene s) async {
  await until(
    t,
    s,
    'the line says Not sent',
    () => notSentText.evaluate().length == 1,
  );
  expect(resendText, findsOneWidget);
  expect(
    said(),
    findsOneWidget,
    reason: 'in the chat only, not also in the box',
  );
  expect(s.h.box(t), '', reason: 'the box is empty');
}

void main() {
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(RustLib.dispose);

  testWidgets('look 14: sending fails: Not sent, the reason, Resend', (
    WidgetTester t,
  ) async {
    final s = await openChat(t);
    s.rig.cloudHttp.refusing['admin_view_send'] = (400, 'P0001');
    await s.h.send(t, words);
    await notSentLine(t, s);
    expect(
      find.text('Something went wrong on our side. Try again.'),
      findsOneWidget,
      reason: 'the reason is named',
    );
    await s.h.close(t);
  });

  testWidgets(
    'look 16, 21: a chat line refused by the server: Not sent, the reason, Resend; Resend once sends it once',
    (WidgetTester t) async {
      final s = await openChat(t);
      refuse(s);
      await s.h.send(t, words);
      await notSentLine(t, s);
      expect(
        find.text(reasonText),
        findsOneWidget,
        reason: 'the reason is named',
      );
      final sends = talks().length;
      s.rig.cloudHttp.refusing.clear();
      await t.tap(resendText);
      await s.h.go(t);
      await until(t, s, 'Not sent goes', () => notSentText.evaluate().isEmpty);
      expect(resendText, findsNothing);
      expect(said(), findsOneWidget);
      expect(s.h.box(t), '');
      expect(talks(), hasLength(sends + 1), reason: 'sent once more');
      expect(
        talks().map((m) => m['answer_id']).toSet(),
        hasLength(1),
        reason: 'the same id, so the computer applies it once',
      );
      await s.h.close(t);
    },
  );

  testWidgets(
    'look 16: sent again and refused again: Not sent once, every try has the same id',
    (WidgetTester t) async {
      final s = await openChat(t);
      refuse(s);
      await s.h.send(t, words);
      await notSentLine(t, s);
      await t.tap(resendText);
      await s.h.go(t, 60);
      await notSentLine(t, s);
      expect(
        talks().length,
        greaterThan(1),
        reason: 'setup: it was tried again',
      );
      expect(
        talks().map((m) => m['answer_id']).toSet(),
        hasLength(1),
        reason: 'the computer applies it once',
      );
      await s.h.close(t);
    },
  );

  testWidgets(
    'look 26: an answer refused by the server: Not sent, the reason, Resend on the question; Resend once sends it once',
    (WidgetTester t) async {
      final s = RealRepoScene();
      await s.start(t);
      final q = QRig();
      await s.computer(t, [q.q('Q-1', topic: 'chat', sub: 's1', at: 3)]);
      await s.h.openTab(t, 'Questions');
      refuse(s);
      await t.tap(find.text('text Q-1'));
      await s.h.go(t);
      await t.tap(find.text('b'));
      await s.h.go(t);
      await t.tap(k('admin-questions-back'));
      await s.h.go(t);
      await t.tap(k('admin-send-sub-chat|s1'));
      await s.h.go(t);
      await t.tap(find.text('text Q-1'));
      await s.h.go(t);
      await until(
        t,
        s,
        'the question says Not sent',
        () => notSentText.evaluate().isNotEmpty,
      );
      expect(notSentText, findsOneWidget);
      expect(resendText, findsOneWidget);
      expect(find.text(reasonText), findsOneWidget);
      final sends = sealedWith('answer').length;
      expect(sends, greaterThan(0), reason: 'setup: it was tried');
      s.rig.cloudHttp.refusing.clear();
      await t.tap(resendText);
      await s.h.go(t);
      await until(t, s, 'Not sent goes', () => notSentText.evaluate().isEmpty);
      expect(sealedWith('answer'), hasLength(sends + 1));
      expect(
        sealedWith('answer').map((m) => m['answer_id']).toSet(),
        hasLength(1),
        reason: 'the same id',
      );
      await s.h.close(t);
    },
  );
}

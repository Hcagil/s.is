import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/data/crypto/rust/frb_generated.dart';
import 'package:sis/features/admin_panels/presentation/admin_design_preview.dart';

import '../../../support/admin_door_rig.dart';
import '../../../support/marks_page_host.dart' show MarksHandleFake;
import '../../../support/mock_list_host.dart';
import 'admin_look_mock_refused_real_repo_test.dart'
    show refuse, resendText, until;
import 'admin_mock_take_back_real_repo_test.dart' show RealRepoScene;

class MarksScene {
  MarksScene({MarksScene? before}) {
    s = RealRepoScene(
      before: before?.s,
      handle: () =>
          MarksHandleFake(Uri.parse('http://127.0.0.1:4321/t0/index.html')),
      more: [
        previewMarksViewProvider.overrideWithValue((uri, onMarks) {
          shown.add(uri);
          report = onMarks;
          return Text('marks page $uri');
        }),
      ],
    );
  }
  late final RealRepoScene s;
  final shown = <Uri>[];
  void Function(int, String)? report;

  Future<void> open(WidgetTester t) async {
    await s.h.openMock(t, 'f1');
    await until(
      t,
      s,
      'setup: the marks page is open',
      () => find.textContaining('marks page').evaluate().isNotEmpty,
    );
  }
}

void main() {
  setUp(() => RustLib.initMock(api: LinkRustApi()));
  tearDown(RustLib.dispose);
  final notSent = find.text('Marks not sent: Chat list');
  List<Map<String, dynamic>> tries() => LinkRustApi.current.sealed
      .where((m) => '${m['text']}'.startsWith('Chat list:'))
      .toList();

  void refused() {
    expect(notSent, findsOneWidget);
    expect(
      find.text("You don't have permission to do that."),
      findsOneWidget,
      reason: 'the reason is named',
    );
    expect(resendText, findsOneWidget);
  }

  for (final way in ['after a lock', 'after a restart']) {
    testWidgets(
      'look 46, 47: refused marks are still there $way, with the reason; Resend sends them once',
      (WidgetTester t) async {
        var m = MarksScene();
        await m.s.start(t);
        await m.open(t);
        refuse(m.s);
        m.report!(1, 'rwr');
        await m.s.h.go(t, 40);
        await t.tap(k('admin-marks-send'));
        await until(
          t,
          m.s,
          'Marks not sent',
          () => notSent.evaluate().isNotEmpty,
        );
        refused();
        final before = tries().length;
        if (way == 'after a lock') {
          await m.s.h.away(t, const Duration(minutes: 1));
          expect(m.s.h.unlocked, isFalse, reason: 'setup: locked');
          await m.s.h.back(t);
          await until(t, m.s, 'setup: unlocked', () => m.s.h.unlocked);
        } else {
          await m.s.h.close(t);
          m = MarksScene(before: m);
          await m.s.start(t);
        }
        if (find.textContaining('marks page').evaluate().isEmpty) {
          await m.open(t);
        }
        await m.s.h.go(t, 40);
        refused();
        expect(
          Uri.decodeComponent(m.shown.last.toString()),
          contains('rwr'),
          reason: 'the page gets his marks back',
        );
        expect(tries(), hasLength(before), reason: 'not sent again by itself');
        m.s.rig.cloudHttp.refusing.clear();
        await t.tap(resendText);
        await until(
          t,
          m.s,
          'Marks not sent goes',
          () => notSent.evaluate().isEmpty,
        );
        expect(tries(), hasLength(before + 1), reason: 'sent once more');
        expect(
          {for (final x in tries()) x['answer_id']},
          hasLength(1),
          reason: 'the same id',
        );
        await m.s.h.close(t);
      },
    );
  }
}

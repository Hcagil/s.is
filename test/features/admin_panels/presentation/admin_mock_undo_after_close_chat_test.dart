import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_in_chat.dart';
import '../../../support/mock_list_host.dart' show redNumber, k;
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/take_back_host.dart';

void main() {
  for (final undo in [false, true]) {
    testWidgets(
      'the red number stays after closing the bar (undo first: $undo)',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        expect(redNumber(2), findsOneWidget);
        await h.approve(t, 'f1');
        expect(redNumber(1), findsOneWidget);
        if (undo) await h.press(t, undoButton);
        await h.press(t, k('admin-mock-undo-close'));
        expect(undoBar, findsNothing);
        expect(redNumber(1), findsOneWidget);
        await h.close(t);
      },
    );
  }
  final r = LinksRig();
  setUpAll(loadAppFont);
  setUp(r.setUp);
  final c = MockInChat(r);
  for (final fail in [false, true]) {
    linksScene(
      r,
      'in a chat Undo, sending fails: $fail, then X',
      semantics: false,
      (t) async {
        c.load();
        await c.toCard(t);
        await r.tapKey(t, 'admin-mock-row-f1');
        await r.tapKey(t, 'admin-preview-approve');
        if (fail) r.q.repo.sendResult = const Err(NetworkFailure('x'));
        await r.tapKey(t, 'admin-mock-undo');
        expect(
          barSays(fail ? 'Not sent. The approval still counts.' : 'Taken back'),
          findsOneWidget,
        );
        expect(retryButton, fail ? findsOneWidget : findsNothing);
        expect(undoButton, findsNothing);
        final sent = r.q.repo.sent.length;
        await r.tapKey(t, 'admin-mock-undo-close');
        expect(undoBar, findsNothing);
        expect(r.q.repo.sent.length, sent);
        r.q.repo.sendResult = null;
      },
    );
  }
}

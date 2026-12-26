import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_in_chat.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/take_back_host.dart';

void main() {
  final r = LinksRig();
  setUpAll(loadAppFont);
  setUp(r.setUp);
  final c = MockInChat(r);
  for (final o in const [
    Offset(-300, 0),
    Offset(300, 0),
    Offset(0, -300),
    Offset(0, 300),
  ]) {
    linksScene(
      r,
      'in a chat a swipe $o on the bar does nothing and Undo works',
      semantics: false,
      (t) async {
        c.load();
        await c.toCard(t);
        await r.tapKey(t, 'admin-mock-row-f1');
        await r.tapKey(t, 'admin-preview-approve');
        expect(undoBar, findsOneWidget);
        final sent = r.q.repo.sent.length;
        final b = t.getRect(undoBar);
        await t.dragFrom(Offset(b.left + 12, b.center.dy), o);
        await r.go(t);
        expect(
          byK('admin-conv-tile-c1'),
          findsNothing,
          reason: 'still in the chat',
        );
        expect(undoBar, findsOneWidget);
        await r.tapKey(t, 'admin-mock-undo');
        expect(r.q.repo.sent.length, sent + 1);
      },
    );
  }
}

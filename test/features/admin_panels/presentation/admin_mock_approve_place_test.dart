import 'package:flutter_test/flutter_test.dart';

import '../../../support/mock_in_chat.dart';
import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

void main() {
  final r = LinksRig();
  setUpAll(loadAppFont);
  setUp(r.setUp);
  final c = MockInChat(r);

  linksScene(
    r,
    'point 4a: after Approve from a chat card he is at exactly the same place in the scrolled-up chat',
    semantics: false,
    (t) async {
      c.load();
      await c.toCard(t);
      final before = c.places(t);
      expect(before.keys, isNot(contains('m59')), reason: 'setup: scrolled up');
      await r.tapKey(t, 'admin-mock-row-f1');
      await t.tap(byK('admin-preview-approve'));
      expect(await c.untilClosed(t), isTrue, reason: 'setup: closed');
      await r.go(t, 40);
      c.samePlaces(t, before);
    },
  );
}

import 'package:flutter_test/flutter_test.dart';

import '../../support/sis_ui.dart';
import 'drafts_widget_test.dart' hide main;

void main() {
  testWidgets(
    'two refused texts and a text being typed: all kept, in order, one per line, one notice',
    (WidgetTester t) async {
      final w = World();
      await start(t, w);
      await openChat(t, 'c1');
      await sendText(t, 'a');
      await sendText(t, 'b');
      await sendText(t, 'c');
      await settle(t);
      await type(t, 'typed');
      await settle(t);

      w.chat.fail(0, refused);
      await settle(t);

      expect(composerText(t), 'a\ntyped');
      expect(notice, findsOneWidget);
      expect(w.chat.asked, hasLength(2));

      await drainNotice(t);
      expect(notice, findsNothing);

      w.chat.fail(1, refused);
      await settle(t);

      expect(composerText(t), 'a\nb\ntyped');
      expect(notice, findsNothing);
      expect(w.chat.asked, hasLength(3));

      w.chat.ok(2);
      await settle(t);
      expect(composerText(t), 'a\nb\ntyped');
      expect(notice, findsNothing);
    },
  );

  testWidgets(
    'a refused text never overwrites a running edit and comes back when the edit ends',
    (WidgetTester t) async {
      final w = World();
      await start(t, w);
      await openChat(t, 'c1');
      await sendText(t, 'one');
      await settle(t);
      await cardAction(t, 'mine', 'edit');
      expect(editBar, findsOneWidget);
      expect(composerText(t), 'see you at 5');
      await type(t, 'see you at 6');

      w.chat.fail(0, refused);
      await settle(t);

      expect(editBar, findsOneWidget);
      expect(composerText(t), 'see you at 6');

      await t.tap(byKey('edit-cancel'));
      await settle(t);

      expect(editBar, findsNothing);
      expect(composerText(t), 'one');
      await drainNotice(t);
    },
  );
}

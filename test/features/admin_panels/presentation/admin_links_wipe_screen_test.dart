import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const open = 'Q-M-00001';
const closedOne = 'Q-M-00002';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  Future<void> talk(WidgetTester t) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Decide $open and $closedOne'),
      r.q.q(open, conv: 'c1'),
      decided(closedOne, answer: 'take the blue one', conv: 'c1'),
    ]);
    await r.open(t);
    await r.talk(t, 'c1');
  }

  final pages =
      <String, ({Future<void> Function(WidgetTester) show, String text})>{
        'the open question': (
          show: (t) => r.tapLink(t, open, within: 'admin-msg-m1'),
          text: 'text $open',
        ),
        'the decided question': (
          show: (t) => r.tapLink(t, closedOne, within: 'admin-msg-m1'),
          text: 'take the blue one',
        ),
        'the conversation opened from a question': (
          show: (t) async {
            await r.tapLink(t, closedOne, within: 'admin-msg-m1');
            await r.tapKey(t, 'admin-question-conv-$closedOne');
          },
          text: 'Topic c1',
        ),
      };

  for (final MapEntry(key: name, value: page) in pages.entries) {
    linksScene(
      r,
      'a wipe takes the content of $name off the screen, and Back never shows it again',
      semantics: false,
      (t) async {
        await talk(t);
        await page.show(t);
        expect(
          find.text(page.text),
          findsWidgets,
          reason: 'setup: the page is open',
        );
        r.q.repo.statusResult = const Ok<AdminStatus?>(null);
        await r.q.container.read(adminPanelsProvider.notifier).refresh();
        void nothingShown() {
          expect(find.text(page.text), findsNothing);
          for (final id in [open, closedOne]) {
            expect(find.textContaining(id, findRichText: true), findsNothing);
          }
        }

        await t.pump(const Duration(seconds: 6));
        await r.go(t);
        nothingShown();
        for (var back = 0; back < 3; back++) {
          await t.binding.handlePopRoute();
          for (var frame = 0; frame < 12; frame++) {
            await t.pump(const Duration(milliseconds: 40));
            nothingShown();
          }
        }
        expect(t.takeException(), isNull);
      },
    );
  }

  linksScene(
    r,
    'without a connection the links stay links and open their pages',
    semantics: false,
    (t) async {
      await talk(t);
      r.q.repo.statusResult = const Err(NetworkFailure('x'));
      r.q.repo.sendResult = const Err(NetworkFailure('x'));
      await r.q.advance(t, const Duration(seconds: 30));
      await r.go(t);
      expect(
        byK('admin-conn-offline'),
        findsOneWidget,
        reason: 'setup: offline',
      );
      expect(linksOnScreen(t), containsAll([open, closedOne]));
      for (final id in [open, closedOne]) {
        await r.tapLink(t, id, within: 'admin-msg-m1');
        expect(find.text('text $id'), findsOneWidget);
        await r.tapKey(t, 'admin-question-conv-$id');
        expect(byK('admin-msg-m1'), findsOneWidget);
        expect(byK('admin-questions-back'), findsNothing);
        await r.back(t);
        await r.back(t);
      }
      expect(r.q.repo.sent, isEmpty);
    },
  );
}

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

  bool unlocked() => r.q.container.read(adminPanelsProvider).hasSnapshot;

  String stored() => r.q.snaps.saved?.snapshot.toJson().toString() ?? '';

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

  /// The pages a link can lead to: how to get there, and a text only they show.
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
    linksScene(r, 'a lock closes $name', semantics: false, (t) async {
      await talk(t);
      await page.show(t);
      expect(
        find.text(page.text),
        findsWidgets,
        reason: 'setup: the page is open',
      );
      r.q.unlock.result = AdminUnlockResult.cancelled;
      r.q.toBackground(t);
      r.q.now = r.q.now.add(const Duration(minutes: 3));
      await t.pump(const Duration(minutes: 3));
      expect(unlocked(), isFalse, reason: 'setup: locked');
      r.q.toForeground(t);
      await r.go(t, 30);
      expect(find.text(page.text, skipOffstage: false), findsNothing);
      expect(byK('admin-questions-back'), findsNothing);
      expect(byK('admin-talk-input'), findsNothing);
      expect(
        find.textContaining(closedOne, findRichText: true, skipOffstage: false),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    });
  }

  final wipes = <String, Result<AdminStatus?>>{
    'not the owner any more': const Ok<AdminStatus?>(null),
    'unlinked': const Ok(AdminStatus(AdminLinkPhase.unlinked, epoch: 0)),
  };
  for (final MapEntry(key: name, value: status) in wipes.entries) {
    linksScene(
      r,
      'a wipe ($name) takes the decided questions from the store and the screen',
      (t) async {
        await talk(t);
        expect(
          stored(),
          contains('take the blue one'),
          reason: 'setup: stored',
        );
        await r.tapLink(t, closedOne, within: 'admin-msg-m1');
        expect(
          find.text('take the blue one'),
          findsOneWidget,
          reason: 'setup: on screen',
        );
        r.q.repo.statusResult = status;
        await r.q.container.read(adminPanelsProvider.notifier).refresh();
        await r.q.advance(t, const Duration(seconds: 6));
        await r.go(t);
        expect(stored(), isNot(contains('take the blue one')));
        expect(stored(), isNot(contains(closedOne)));
        expect(
          find.text('take the blue one', skipOffstage: false),
          findsNothing,
        );
        for (var i = 0; i < 3; i++) {
          expect(
            find.textContaining(closedOne, findRichText: true),
            findsNothing,
          );
          await r.back(t);
        }
      },
    );
  }
}

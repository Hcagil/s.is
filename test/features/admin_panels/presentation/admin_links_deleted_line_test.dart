import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';
const line = 'admin-question-conv-$id';
const deleted = 'c-9471';

void main() {
  final r = LinksRig();
  setUp(r.setUp);

  /// The line that should appear for a question whose conversation is deleted.
  Future<void> deletedLine(WidgetTester t, String words) async {
    expect(
      find.descendant(
        of: byK(line),
        matching: find.text(words),
        matchRoot: true,
      ),
      findsOneWidget,
      reason: 'the line shows the correct text',
    );
    expect(
      find.textContaining('9471', findRichText: true),
      findsNothing,
      reason: 'the internal number is not shown in rich text',
    );
    expect(
      find.bySemanticsLabel(RegExp('9471')),
      findsNothing,
      reason: 'the internal number is not in semantics',
    );
    await t.tap(byK(line), warnIfMissed: false);
    await r.go(t);
    expect(
      byK('admin-questions-back'),
      findsOneWidget,
      reason: 'Back remains available',
    );
    expect(
      byK('admin-talk-input'),
      findsNothing,
      reason: 'no talk input is shown',
    );
    expect(r.q.repo.sent, isEmpty, reason: 'no message sent');
  }

  final kinds = <String, AdminItem Function(String? conv)>{
    'an open': (conv) => r.q.q(id, conv: conv),
    'a decided': (conv) => decided(id, conv: conv),
  };

  for (final MapEntry(key: kind, value: make) in kinds.entries) {
    for (final MapEntry(key: locale, value: words) in {
      const Locale('en'): 'Talk: deleted conversation',
      const Locale('tr'): 'Talk: deleted conversation',
    }.entries) {
      linksScene(
        r,
        'on a phone in $locale: $kind question of a deleted conversation says so, cannot be tapped and shows no number',
        (t) async {
          r.load([
            convOf('c2', topic: 'Notes'),
            says('c2', 'n1', 'See $id'),
            make(deleted),
          ]);
          await r.openIn(t, locale, 'c2');
          await r.tapLink(t, id, within: 'admin-msg-n1');
          expect(
            byK('admin-questions-back'),
            findsOneWidget,
            reason: 'setup: the question is open',
          );
          await deletedLine(t, words);
        },
      );

      linksScene(
        r,
        'on a phone in $locale: the line of $kind question changes to it when the conversation is deleted while the page is open',
        (t) async {
          r.load([
            convOf('c2', topic: 'Notes'),
            says('c2', 'n1', 'See $id'),
            convOf(deleted, topic: 'Colours'),
            make(deleted),
          ]);
          await r.openIn(t, locale, 'c2');
          await r.tapLink(t, id, within: 'admin-msg-n1');
          expect(
            find.text('Talk: Colours'),
            findsOneWidget,
            reason: 'initially shows the conversation name',
          );
          Color? colour() =>
              spansOnScreen(t)
                  .firstWhere((s) => s.text.startsWith('Talk: '))
                  .style
                  .color;
          final before = colour();
          await r.change(t, items: [gone('c:$deleted', 'talk')]);
          expect(
            find.text('Talk: Colours'),
            findsNothing,
            reason: 'conversation name disappears',
          );
          expect(colour(), isNot(before), reason: 'line becomes grey');
          await deletedLine(t, words);
        },
      );
    }
  }

  test('the words of the line are the approved ones', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final tr = lookupAppLocalizations(const Locale('tr'));
    expect(en.adminQuestionTalkDeleted, 'Talk: deleted conversation');
    expect(tr.adminQuestionTalkDeleted, 'Talk: silinmiş konuşma');
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/admin_open_pages.dart' show TextActions;
import '../../../support/admin_questions_rig.dart';
import '../../../support/mock_list_host.dart' show k;
import '../../../support/page_walk.dart' show loadAppFonts;
import '../../../support/take_back_host.dart' show TakeBackHost;
import '../../../support/talk_picker_host.dart' show talkBridge;
import 'admin_look_cards_tasks_test.dart' show data;
import 'admin_look_talk_more_test.dart' show arrives, file, openChat, write;

/// The back arrow [back] stands in one round shape.
void isRound(WidgetTester t, Finder back, String page) {
  expect(back, findsOneWidget, reason: page);
  final shapes = t
      .widgetList<DecoratedBox>(
        find.descendant(of: back, matching: find.byType(DecoratedBox)),
      )
      .map((b) => b.decoration)
      .whereType<BoxDecoration>();
  expect(
    shapes.where((d) => d.shape == BoxShape.circle),
    hasLength(1),
    reason: page,
  );
}

/// The rounded card around [f]: a Material with a RoundedRectangleBorder, or a
/// Container/DecoratedBox whose BoxDecoration has a borderRadius and a border.
Rect cardRect(WidgetTester t, Finder f) => t.getRect(
  find
      .ancestor(
        of: f,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Material && w.shape is RoundedRectangleBorder ||
              w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).borderRadius != null &&
                  (w.decoration as BoxDecoration).border != null,
        ),
      )
      .first,
);

void main() {
  setUpAll(loadAppFonts);
  final rig = QRig();
  const phone = Size(412, 900);

  group('over the rig', () {
    setUp(rig.setUp);

    testWidgets(
      'look 22: the back arrow is round on a question, a card and a task',
      (WidgetTester t) async {
        rig.load([rig.q('Q-1', at: 2), ...data()]);
        await rig.open(t, size: phone);
        await rig.openRow(t, 'Q-1');
        isRound(t, k('admin-questions-back'), 'question');
        await rig.tapBack(t);
        await rig.tapTab(t, 'Cards');
        await t.tap(k('admin-card-tile-C-1'));
        await t.pumpAndSettle();
        isRound(t, k('admin-card-back'), 'card');
        await rig.tapTab(t, 'Tasks');
        await t.tap(k('admin-tasks-part-all'));
        await t.pumpAndSettle();
        await t.tap(find.text('a running task'));
        await t.pumpAndSettle();
        isRound(t, k('admin-task-details-back'), 'task');
      },
    );

    testWidgets('look 22: the back arrow is round in a chat and in notes.md', (
      WidgetTester t,
    ) async {
      final h = TakeBackHost(
        more: [adminFileActionsProvider.overrideWithValue(TextActions())],
      );
      await h.start(t);
      await arrives(
        t,
        h,
        file('fm', 'notes.md', 'text/markdown', '3'),
        Ok(write(h, 'notes.md')),
      );
      await openChat(t, h);
      isRound(t, k('admin-talk-back'), 'chat');
      await t.tap(find.text('notes.md'));
      await h.go(t, 40);
      await t.pump(const Duration(seconds: 1));
      expect(
        find.textContaining('secret text of the file', findRichText: true),
        findsWidgets,
        reason: 'setup: notes.md is open',
      );
      isRound(
        t,
        find
            .byWidgetPredicate((w) => '${w.runtimeType}' == 'SisBackButton')
            .hitTestable(),
        'notes.md',
      );
      await h.close(t);
    });

    testWidgets(
      'look 33: the same space between groups on Questions, Tasks and Mocks',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        AdminItem q(int seq, String id, String topic) => AdminItem(
          id: 'q:$id',
          kind: 'question',
          seq: seq,
          removed: false,
          fields: {
            'id': id,
            'question': 'text $id',
            'answers': ['a', 'b'],
            'topic': topic,
            'sub': 's',
            'at': 2,
          },
        );
        await h.computer(
          t,
          (seq) => [
            q(seq, 'Q-1', 'chat'),
            q(seq, 'Q-2', 'release'),
            AdminItem(
              id: 'dashboard',
              kind: 'dashboard',
              seq: seq,
              removed: false,
              fields: {
                'working': [],
                'bridge_uid': talkBridge,
                'mock_topics': {'5': 'chat', '7': 'groups'},
                'sessions': [
                  {
                    'name': 'A',
                    'ctx': 1,
                    'counts': {'running': 1, 'pending': 1},
                    'todo': [],
                    'rows': [
                      for (final s in ['running', 'pending'])
                        {
                          'state': s,
                          'goal': '$s task',
                          'name': '$s task',
                          'about': 'x',
                          'waits': '',
                        },
                    ],
                  },
                ],
              },
            ),
          ],
        );
        double gap(Finder one, Finder two) {
          final a = cardRect(t, one);
          final b = cardRect(t, two);
          final up = a.top < b.top ? a : b;
          final down = a.top < b.top ? b : a;
          return down.top - up.bottom;
        }

        final mocks = gap(k('admin-mock-f1'), k('admin-mock-f2'));
        await h.openTab(t, 'Tasks');
        await h.tap(t, 'admin-tasks-part-all');
        await h.go(t);
        final tasks = gap(
          k('admin-tasks-group-working'),
          k('admin-tasks-group-notStarted'),
        );
        await h.openTab(t, 'Questions');
        final questions = gap(k('admin-question-Q-1'), k('admin-question-Q-2'));
        expect(mocks, greaterThan(0));
        expect(tasks, moreOrLessEquals(mocks, epsilon: 1));
        expect(questions, moreOrLessEquals(mocks, epsilon: 1));
        await h.close(t);
      },
    );
  });
}

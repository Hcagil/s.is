import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

/// Returns the decoration string list for the answer card at index [i].
List<String> look(WidgetTester t, int i) => find
    .descendant(
      of: byK('admin-question-choice-$id-$i'),
      matching: find.byType(DecoratedBox),
      matchRoot: true,
    )
    .evaluate()
    .map((e) => (e.widget as DecoratedBox).decoration.toString())
    .toList();

final r = LinksRig();
const id = 'Q-M-00001';

void main() {
  setUp(r.setUp);
  linksScene(r, 'picked: the first page shows and sends the newer answer', (
    t,
  ) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Please decide $id'),
      r.q.q(id, conv: 'c1'),
    ]);
    await r.open(t, size: const Size(411, 1400));

    // Open first page and pick 'a'
    await r.q.openRow(t, id);
    await r.q.pick(t, 'a');

    // Back to list and reopen
    await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await r.go(t);

    // Get selected card decoration
    final selected = look(t, 0);

    // Go to conversation
    await r.tapKey(t, 'admin-question-conv-$id');
    // From conversation open same question by number
    await r.tapLink(t, id, within: 'admin-msg-m1');

    // Pick 'b' on second page
    await r.q.pick(t, 'b');

    // Back to conversation then to question page
    await r.back(t);
    await r.back(t);

    // Verify page 2 shows 'b'
    expect(look(t, 1), selected, reason: 'the first page shows b');
    // Verify page 1 does not show 'a'
    expect(look(t, 0), isNot(selected), reason: 'a is not shown as chosen');

    // Send from question page
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await r.go(t);
    await r.tapKey(t, 'admin-end-send-other|');
    expect(r.q.repo.sent.last['answer'], 'b', reason: 'Send sends b');
  }, semantics: false);

  linksScene(r, 'typed: the first page shows and sends the newer text', (
    t,
  ) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Please decide $id'),
      r.q.q(id, conv: 'c1'),
    ]);
    await r.open(t, size: const Size(411, 1400));

    // Open first page
    await r.q.openRow(t, id);

    // Open text editor
    await r.tapKey(t, 'admin-question-choice-$id-other');
    await r.q.writeAndSave(t, id, 'first words');

    // Back to list and reopen
    await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await r.go(t);

    // Go to conversation
    await r.tapKey(t, 'admin-question-conv-$id');
    // From conversation open same question by number
    await r.tapLink(t, id, within: 'admin-msg-m1');

    // On number page, open text editor if not already
    if (byK('admin-question-text-$id').evaluate().isEmpty) {
      await r.tapKey(t, 'admin-question-choice-$id-other');
    }
    await r.q.writeAndSave(t, id, 'second words');

    // Back to conversation then to question page
    await r.back(t);
    await r.back(t);

    // Verify new text shown
    expect(
      find.textContaining('second words'),
      findsWidgets,
      reason: 'the first page shows the new text',
    );
    expect(
      find.textContaining('first words'),
      findsNothing,
      reason: 'the old text is gone',
    );

    // Send from question page
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await r.go(t);
    await r.tapKey(t, 'admin-end-send-other|');
    expect(
      r.q.repo.sent.last['answer'],
      'second words',
      reason: 'Send sends the newer text',
    );
  }, semantics: false);

  linksScene(r, 'three pages: every page shows the newest', (t) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Please decide $id'),
      r.q.q(id, conv: 'c1'),
    ]);
    await r.open(t, size: const Size(411, 1400));

    // Open first page and pick 'a'
    await r.q.openRow(t, id);
    await r.q.pick(t, 'a');

    // Back to list and reopen
    await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await r.go(t);

    // Get selected card decoration
    final selected = look(t, 0);

    // Go to conversation
    await r.tapKey(t, 'admin-question-conv-$id');
    // Page 2
    await r.tapLink(t, id, within: 'admin-msg-m1');
    // Page 3
    await r.tapKey(t, 'admin-question-conv-$id');
    await r.tapLink(t, id, within: 'admin-msg-m1');

    // Pick 'b' on page 3
    await r.q.pick(t, 'b');

    // Back to conversation then to page 2
    await r.back(t);
    await r.back(t);

    // Page 2 shows 'b'
    expect(look(t, 1), selected, reason: 'page 2 shows b');

    // Back to conversation then to page 1
    await r.back(t);
    await r.back(t);

    // Page 1 shows 'b'
    expect(look(t, 1), selected, reason: 'page 1 shows b');

    // Send from question page
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await r.go(t);
    await r.tapKey(t, 'admin-end-send-other|');
    expect(r.q.repo.sent.last['answer'], 'b', reason: 'Send sends b');
  }, semantics: false);
  linksScene(r, 'picked: Send sends the newer answer', (t) async {
    r.load([
      convOf('c1'),
      says('c1', 'm1', 'Please decide $id'),
      r.q.q(id, conv: 'c1'),
    ]);
    await r.open(t, size: const Size(411, 1400));

    // Open first page and pick 'a'
    await r.q.openRow(t, id);
    await r.q.pick(t, 'a');

    // Back to list and reopen
    await t.fling(find.byType(PageView), const Offset(400, 0), 1000);
    await r.go(t);

    // Go to conversation
    await r.tapKey(t, 'admin-question-conv-$id');
    // From conversation open same question by number
    await r.tapLink(t, id, within: 'admin-msg-m1');

    // Pick 'b' on second page
    await r.q.pick(t, 'b');

    // Back to conversation then to question page
    await r.back(t);
    await r.back(t);

    // Send from question page
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await r.go(t);
    await r.tapKey(t, 'admin-end-send-other|');
    expect(r.q.repo.sent.last['answer'], 'b', reason: 'Send sends b');
  }, semantics: false);
}

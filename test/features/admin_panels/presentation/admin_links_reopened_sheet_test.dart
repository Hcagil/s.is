import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';

const id = 'Q-M-00001';

/// A question that changes on the computer while its page is open from a mock half‑sheet.
void main() {
  final r = LinksRig();
  setUp(r.setUp);

  /// Open the mock half‑sheet, type in the chat, tap the question link.
  Future<void> openInSheet(WidgetTester t, AdminItem question) async {
    r.transfer.receiveResult = Ok('/tmp/in/a.zip');
    r.load(
      [
        convOf('c1'),
        says('c1', 'm1', 'Mock-M-00005 is ready'),
        says('c1', 'm2', 'newest: $id', at: 2000, seq: 5),
        question,
      ],
      files: [mockFile('f1', 5, '1' * 32, version: 1)],
    );
    await r.open(t, size: const Size(411, 1200));
    await r.talk(t, 'c1');
    await r.tapLink(t, 'Mock-M-00005', within: 'admin-msg-m1');
    await r.tapKey(t, 'admin-preview-chat');
    await r.type(t, 'typed in the sheet');
    await t.ensureVisible(byK('admin-msg-m2'));
    await r.go(t);
    await r.tapLink(t, id, within: 'admin-msg-m2');
    expect(
      find.text('text $id'),
      findsOneWidget,
      reason: 'setup: the question is shown',
    );
  }

  /// Return to the mock half‑sheet from the question page.
  Future<void> backToSheet(WidgetTester t, {required bool phone}) async {
    if (phone) {
      await r.back(t);
    } else {
      await r.tapKey(t, 'admin-questions-back');
    }
    expect(byK('admin-questions-back'), findsNothing);
    expect(byK('admin-msg-m2'), findsOneWidget);
    expect(find.text('mock view'), findsOneWidget);
    expect(r.box(t), 'typed in the sheet');
  }

  for (final phone in [true, false]) {
    final way = phone ? "the phone's Back" : 'the Back arrow';
    linksScene(
      r,
      'half sheet of a mock: an open question decided meanwhile turns read only; $way leads to the sheet',
      (t) async {
        await openInSheet(t, r.q.q(id, conv: 'c1'));
        expect(
          byK('admin-question-choice-$id-0'),
          findsOneWidget,
          reason: 'setup: open',
        );
        await r.change(
          t,
          items: [
            gone('q:$id', 'question', seq: 20),
            decided(id, answer: 'take the blue one', conv: 'c1', seq: 21),
          ],
        );
        expect(find.text('text $id'), findsOneWidget);
        expect(find.text('take the blue one'), findsOneWidget);
        expect(byK('admin-decided-answer'), findsOneWidget);
        expect(byK('admin-question-choice-$id-0'), findsNothing);
        await backToSheet(t, phone: phone);
        await r.tapLink(t, id, within: 'admin-msg-m2');
        expect(find.text('take the blue one'), findsOneWidget);
        await backToSheet(t, phone: phone);
      },
    );

    linksScene(
      r,
      'half sheet of a mock: a decided question sent back meanwhile can be answered; $way leads to the sheet',
      (t) async {
        await openInSheet(t, decided(id, conv: 'c1'));
        expect(
          byK('admin-question-choice-$id-0'),
          findsNothing,
          reason: 'setup: read only',
        );
        await r.change(
          t,
          items: [
            gone('d:$id', 'decided', seq: 20),
            r.q.q(id, conv: 'c1', seq: 21),
          ],
        );
        expect(find.text('text $id'), findsOneWidget);
        expect(byK('admin-question-choice-$id-0'), findsOneWidget);
        await r.q.pick(t, 'b');
        expect(r.q.spy.saved.toString(), contains(id));
        await backToSheet(t, phone: phone);
        expect(r.q.repo.sent.where((m) => m.containsKey('answer')), isEmpty);
      },
    );
  }
}

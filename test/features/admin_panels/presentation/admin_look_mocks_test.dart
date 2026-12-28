import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/marks_page_host.dart'
    show MarksHandleFake, MarksPageHost;
import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_list_host.dart';
import '../../../support/mock_viewer_host.dart' show scene;
import '../../../support/take_back_host.dart';
import '../../../support/talk_picker_host.dart' show talkBridge;

/// A preview whose page can break.
class BreakingHandle extends MarksHandleFake {
  BreakingHandle(super.entryUri);
  final broken = Completer<void>();
  @override
  Future<void> get failed => broken.future;
}

void main() {
  setUpAll(loadAppFont);

  testWidgets(
    'look 08: the chat of a mock has the top and the writing box of a chat, with the number under the name',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      const parts = [
        'admin-talk-back',
        'admin-talk-title',
        'admin-conn-cloud',
        'grey-talk-menu',
        'admin-talk-attach',
        'admin-talk-input',
        'grey-talk-voice',
        'admin-talk-send',
      ];
      await h.openMockChat(t, 'f1');
      await h.go(t);
      for (final p in parts) {
        expect(k(p), findsOneWidget, reason: 'mock chat: $p');
      }
      final title = k('admin-talk-title');
      final name = find.descendant(of: title, matching: find.text('Tag back'));
      final number = find.descendant(
        of: title,
        matching: find.textContaining('00005'),
      );
      expect(
        t.getRect(number).top,
        greaterThanOrEqualTo(t.getRect(name).bottom),
      );
      await t.tap(k('admin-talk-back'));
      await h.go(t);
      await t.pump(const Duration(seconds: 1));
      await t.tap(k('admin-preview-close'));
      await h.go(t);
      await t.pump(const Duration(seconds: 1));
      await h.openTab(t, 'Talk');
      await h.tap(t, 'admin-conv-tile-c1');
      await h.go(t);
      for (final p in parts) {
        expect(k(p), findsOneWidget, reason: 'chat: $p');
      }
      await h.close(t);
    },
  );

  for (final way in ['Approve', 'Take back']) {
    testWidgets(
      'look 40: $way refused: Not sent, the reason and Resend start at the left, under the name',
      (WidgetTester t) async {
        final h = TakeBackHost();
        await h.start(t);
        if (way == 'Take back') {
          await h.dashboard(t, approved: listed([(5, 3)]));
        }
        h.repo.sendResult = const Err(DeniedFailure());
        if (way == 'Approve') {
          await h.approve(t, 'f1');
        } else {
          await h.takeBack(t, 'f1');
        }
        await h.go(t, 20);
        final left = t
            .getRect(
              find.descendant(
                of: mockRow('f1'),
                matching: find.text('Tag back'),
              ),
            )
            .left;
        for (final text in [
          'Not sent',
          "You don't have permission to do that.",
          'Resend',
        ]) {
          expect(
            t.getRect(find.text(text)).left,
            moreOrLessEquals(left, epsilon: 1),
            reason: text,
          );
        }
        await h.close(t);
      },
    );
  }

  testWidgets(
    'look 52: four buttons at the top, cards by area, state and number on each row',
    (WidgetTester t) async {
      final h = TakeBackHost();
      await h.start(t);
      await h.computer(
        t,
        (seq) => [
          AdminItem(
            id: 'dashboard',
            kind: 'dashboard',
            seq: seq,
            removed: false,
            fields: {
              'working': [],
              'sessions': [],
              'bridge_uid': talkBridge,
              'mock_topics': {'5': 'chat', '7': 'groups'},
              'mock_approved': listed([(5, 3)]),
            },
          ),
        ],
      );
      const buttons = {
        'open': 'To check 1',
        'changing': 'Being changed 0',
        'approved': 'Approved 1',
        'all': 'All 2',
      };
      for (final key in buttons.keys) {
        final label = buttons[key]!;
        expect(
          find.descendant(
            of: k('admin-mock-filter-$key'),
            matching: find.text(label),
          ),
          findsOneWidget,
          reason: label,
        );
      }
      await t.ensureVisible(k('admin-mock-filter-all'));
      await t.pump();
      await h.press(t, k('admin-mock-filter-all'));
      const rows = {
        'f1': ('chat', 'Chat', 'Approved', '00005'),
        'f2': ('groups', 'Groups', 'To check', '00007'),
      };
      for (final id in rows.keys) {
        final (area, heading, state, number) = rows[id]!;
        final head = k('admin-mock-group-$area');
        expect(
          find.descendant(of: head, matching: find.text(heading)),
          findsOneWidget,
        );
        for (final w in [state, number]) {
          expect(
            find.descendant(of: mockRow(id), matching: find.textContaining(w)),
            findsWidgets,
            reason: '$id $w',
          );
        }
        final card = find
            .ancestor(
              of: mockRow(id),
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.shape is RoundedRectangleBorder,
              ),
            )
            .first;
        expect(
          find.descendant(of: card, matching: head),
          findsOneWidget,
          reason: 'the row stands in the card of its area',
        );
        expect(
          find.descendant(
            of: card,
            matching: mockRow(id == 'f1' ? 'f2' : 'f1'),
          ),
          findsNothing,
        );
      }
      await h.close(t);
    },
  );

  testWidgets('look 56: a long mock name goes onto a second line', (
    WidgetTester t,
  ) async {
    const name = 'Album covers that everybody in the album can add and change';
    final h = TakeBackHost();
    await h.start(t);
    await h.addMocks(t, [mockItem('f3', 9, name: name, version: 1)]);
    final p = t.renderObject<RenderParagraph>(
      find
          .descendant(
            of: mockRow('f3'),
            matching: find.textContaining('Album covers', findRichText: true),
          )
          .last,
    );
    final all = p.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    expect(
      {for (final b in all) b.top.round()}.length,
      greaterThan(1),
      reason: 'more than one line',
    );
    expect(p.didExceedMaxLines, isFalse, reason: 'the whole name');
    await h.close(t);
  });

  scene('look 49: the page of a mock breaks: it closes and says so', (t) async {
    final handle = BreakingHandle(
      Uri.parse('http://127.0.0.1:4321/t0/index.html'),
    );
    final m = MarksPageHost();
    m.h.openWith = (p) async => handle;
    await m.open(t);
    const words = 'The preview stopped working. Open it again.';
    expect(find.text(words), findsNothing);
    handle.viewerCrashed = true;
    handle.broken.complete();
    await m.settle(t);
    expect(find.textContaining('marks page'), findsNothing, reason: 'closed');
    expect(find.text('below').hitTestable(), findsOneWidget);
    expect(find.text(words), findsOneWidget);
  });
}

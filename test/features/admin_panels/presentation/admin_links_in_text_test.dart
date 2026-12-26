import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/question_links_rig.dart';
import '../../../support/question_links_scene.dart';
import '../../../support/shown_ids.dart';
import '../application/admin_file_fakes.dart';

final r = LinksRig();

Future<void> show(
  WidgetTester t,
  List<AdminItem> items, {
  List<AdminItem> files = const [],
}) async {
  r.load([convOf('c1'), ...items], files: files);
  await r.open(t, size: const Size(411, 1400));
  await r.talk(t, 'c1');
}

void main() {
  setUp(r.setUp);

  linksScene(
    r,
    'point 1: a question number in a manager message is coloured and underlined',
    (t) async {
      await show(t, [
        says('c1', 'm1', 'Look at Q-M-00001 now'),
        r.q.q('Q-M-00001'),
      ]);
      expect(linksOnScreen(t), ['Q-M-00001']);
      final spans = spansOnScreen(t);
      final linkSpan = spans.firstWhere((s) => s.text == shownId('Q-M-00001'));
      final otherSpan = spans.firstWhere((s) => s.text.contains('Look at'));
      expect(linkSpan.style.decoration, TextDecoration.underline);
      expect(linkSpan.style.color, isNotNull);
      expect(linkSpan.style.color, isNot(equals(otherSpan.style.color)));
    },
  );

  const places = {
    'at the start': 'Q-M-00001 is open',
    'at the end': 'please answer Q-M-00001',
    'before a full stop': 'I need Q-M-00001.',
    'in brackets': 'one (Q-M-00001) more',
    'before a comma': 'Q-M-00001, please',
  };
  for (final MapEntry(key: place, value: text) in places.entries) {
    linksScene(r, 'point 1: a number $place is a link', (t) async {
      await show(t, [says('c1', 'm1', text), r.q.q('Q-M-00001')]);
      expect(linksOnScreen(t), ['Q-M-00001']);
      expect(
        find.textContaining(shownId(text), findRichText: true),
        findsOneWidget,
      );
    });
  }

  linksScene(r, 'point 1: the same number twice in one text is two links', (
    t,
  ) async {
    await show(t, [
      says('c1', 'm1', 'Q-M-00001 or again Q-M-00001'),
      r.q.q('Q-M-00001'),
    ]);
    expect(linksOnScreen(t), ['Q-M-00001', 'Q-M-00001']);
  });

  linksScene(r, 'point 2: a mock number of a mock on the phone is a link', (
    t,
  ) async {
    await show(
      t,
      [says('c1', 'm1', 'See Mock-M-00005 today')],
      files: [mockFile('f1', 5, '1' * 32, version: 1)],
    );
    expect(linksOnScreen(t), contains('Mock-M-00005'));
    final spans = spansOnScreen(t);
    final mockSpan = spans.firstWhere(
      (s) => s.text == shownId('Mock-M-00005') && s.recognizer != null,
    );
    expect(mockSpan.style.decoration, TextDecoration.underline);
    expect(mockSpan.recognizer, isNotNull);
  });

  linksScene(
    r,
    'point 3: a number that does not exist stays plain, a known one next to it is a link',
    (t) async {
      await show(t, [
        says(
          'c1',
          'm1',
          'Q-M-00001 and Q-M-99999 and Mock-M-00077 and Q-X-00001',
        ),
        r.q.q('Q-M-00001'),
      ]);
      expect(linksOnScreen(t), ['Q-M-00001']);
      expect(
        find.textContaining(
          shownId('Q-M-00001 and Q-M-99999 and Mock-M-00077 and Q-X-00001'),
          findRichText: true,
        ),
        findsOneWidget,
      );
    },
  );

  linksScene(
    r,
    'point 3: a longer number that starts with a known one stays plain',
    (t) async {
      await show(
        t,
        [
          says('c1', 'm1', 'Q-M-00001 but Q-M-000012 and Mock-M-000051'),
          r.q.q('Q-M-00001'),
        ],
        files: [mockFile('f1', 5, '1' * 32, version: 1)],
      );
      final links = linksOnScreen(t)
          .where((s) => s.startsWith('Q-') || s.startsWith('Mock-'))
          .toList();
      expect(links, ['Q-M-00001']);
    },
  );

  linksScene(r, 'point 3: numbers in my own message stay plain', (t) async {
    await show(t, [
      says('c1', 'm1', 'Decide Q-M-00001'),
      says('c1', 'm2', 'I read Q-M-00001', from: 'owner'),
      r.q.q('Q-M-00001'),
    ]);
    expect(linksOnScreen(t), ['Q-M-00001']);
    expect(
      find.descendant(
        of: byK('admin-msg-m2'),
        matching: find.textContaining(
          shownId('I read Q-M-00001'),
          findRichText: true,
        ),
      ),
      findsOneWidget,
    );
    await r.tapLink(t, 'Q-M-00001', within: 'admin-msg-m2');
    expect(byK('admin-talk-input'), findsOneWidget);
    expect(byK('admin-questions-back'), findsNothing);
  });

  linksScene(
    r,
    'point 1: a number in the caption of a file the manager sent is a link',
    (t) async {
      await show(
        t,
        [r.q.q('Q-M-00001')],
        files: [docFile('f2', '2' * 32, caption: 'Plan for Q-M-00001')],
      );
      expect(linksOnScreen(t), ['Q-M-00001']);
    },
  );

  linksScene(r, 'point 3: a number in the caption of my own file stays plain', (
    t,
  ) async {
    await r.files.save([
      AdminFileEntry(
        id: 'u1',
        dir: AdminFileDir.up,
        name: 'mine.pdf',
        size: 100,
        state: AdminFileState.sent,
        at: testNowSeconds,
        conv: 'c1',
        localPath: '/tmp/out/mine.pdf',
        meta: const AdminFileMeta(caption: 'Mine for Q-M-00001'),
      ),
    ]);
    await show(t, [says('c1', 'm1', 'Decide Q-M-00001'), r.q.q('Q-M-00001')]);
    expect(
      find.textContaining(shownId('Mine for Q-M-00001'), findRichText: true),
      findsOneWidget,
    );
    expect(linksOnScreen(t), ['Q-M-00001']);
  });
}

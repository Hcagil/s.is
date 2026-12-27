import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_list_host.dart';
import '../../../support/spy_admin_draft_store.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;
import 'admin_talk_sending_line_test.dart' show clock;

/// The question id and the three‑line draft.
const ask = 'Q-M-00001';
const three = 'line one\nline two\nline three';

/// Starts the host with the appropriate draft state and loads the
/// conversation with the question and the 30 talk messages.
Future<MockListHost> start(WidgetTester t, {required bool draft}) async {
  final h = MockListHost(
    drafts: SpyAdminDraftStore(draft ? {'talk:c1': three} : null),
  );
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
  await h.computer(
    t,
    (seq) => [
      for (var i = 1; i <= 30; i++)
        AdminItem(
          id: 'm:m$i',
          kind: 'talk',
          seq: seq,
          removed: false,
          fields: {
            'id': 'm$i',
            'at': testNowSeconds + i,
            'from': 'owner',
            'text': 'text m$i',
            'conv': 'c1',
          },
        ),
      AdminItem(
        id: 'q:$ask',
        kind: 'question',
        seq: seq,
        removed: false,
        fields: {
          'id': ask,
          'question': 'text $ask',
          'answers': ['a', 'b'],
          'conv': 'c1',
        },
      ),
    ],
  );
  return h;
}

/// Actions to open a particular place in the UI.
final Map<String, Future<void> Function(WidgetTester, MockListHost)> places = {
  'from a question': (t, h) async {
    await h.openTab(t, 'Questions');
    await t.tap(find.text('text $ask'));
    await h.go(t);
    await h.tap(t, 'admin-question-conv-$ask');
    await h.go(t);
  },
  'half sheet over a mock': (t, h) async {
    await h.openTab(t, 'Mock');
    await h.openMockChat(t, 'f1');
  },
};

/// Checks that the message box is above the keyboard and nothing overflows.
///
/// * `place` – the place to open.
/// * `line` – the line to send before typing the draft, or `null` for none.
/// * `draft` – whether a draft is present.
/// * `size` – the screen size.
/// * `keyboard` – the keyboard height.
Future<void> check(
  WidgetTester t, {
  required String place,
  required String? line,
  required bool draft,
  required Size size,
  required double keyboard,
}) async {
  final h = await start(t, draft: draft && line == null);
  await places[place]!(t, h);

  expect(
    k('admin-talk-input'),
    findsOneWidget,
    reason: 'setup: the chat is open',
  );

  if (line != null) {
    await h.send(t, 'my own words');
    if (line == 'Not sent yet') {
      h.now = h.now.add(const Duration(minutes: 4));
      await t.pump(const Duration(minutes: 4));
      await h.go(t);
    }
  }

  if (draft && line != null) {
    await h.type(t, three);
    await t.pump(const Duration(seconds: 1));
    await h.go(t);
  }

  expect(h.box(t), draft ? three : '', reason: 'setup: the box');
  if (draft) {
    expect(h.drafts.saved['talk:c1'], three, reason: 'setup: saved');
  }

  expect(
    find.textContaining('Not sent yet'),
    line == 'Not sent yet' ? findsOneWidget : findsNothing,
    reason: 'setup: the line above the box',
  );
  // A message on its way stands in the chat with the small clock
  // (Q-M-00695, m-2737); before, a line above the box said "Sending".
  if (line != 'Not sent yet') {
    expect(
      clock,
      line == 'Sending' ? findsOneWidget : findsNothing,
      reason: 'setup: the message on its way',
    );
  }

  await h.tap(t, 'admin-talk-input');
  expect(t.takeException(), isNull, reason: 'setup: fine while upright');

  t.view.physicalSize = size;
  await h.go(t);
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  await h.go(t);

  final error = t.takeException();
  final box = t.getRect(k('admin-talk-input'));
  await h.close(t);

  final seen =
      'box from ${box.top} to ${box.bottom}, overflow: '
      '${error == null ? 'none' : '$error'.split('\n').first}';
  expect(
    box.bottom,
    lessThanOrEqualTo(size.height - keyboard),
    reason: 'the box is above the keyboard; $seen',
  );
  expect(
    box.top,
    greaterThanOrEqualTo(0),
    reason: 'the box is on the screen; $seen',
  );
  expect(error, isNull, reason: 'nothing overflows; $seen');
}

void main() {
  // The font of the app: the test font is much wider than any real one.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final inter = FontLoader('Inter');
    for (final w in [400, 500, 600, 700]) {
      inter.addFont(
        File('assets/fonts/Inter-$w.ttf')
            .readAsBytes()
            .then(ByteData.sublistView),
      );
    }
    await inter.load();
  });

  for (final (name, size, keyboard) in [
    ('on its side, keyboard open', const Size(640, 320), 170.0),
    ('on its side, no keyboard', const Size(640, 320), 0.0),
    ('upright, keyboard open', const Size(411, 891), 320.0),
    ('upright, no keyboard', const Size(411, 891), 0.0),
  ]) {
    for (final place in places.keys) {
      for (final line in [null, 'Sending', 'Not sent yet']) {
        for (final draft in [false, true]) {
          // Skip conditions
          if (place == 'half sheet over a mock' && (line == null || draft)) {
            continue;
          }
          if (line == 'Sending' || draft) {
            if (name != 'on its side, keyboard open') {
              continue;
            }
          }

          testWidgets('$place, $name: ${line ?? 'no line'}, '
              '${draft ? 'draft of three lines' : 'empty box'}: '
              'the message box is above the keyboard and nothing overflows', (
            t,
          ) async {
            await check(
              t,
              place: place,
              line: line,
              draft: draft,
              size: size,
              keyboard: keyboard,
            );
          });
        }
      }
    }
  }
}

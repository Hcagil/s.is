import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/talk_place_rig.dart';
import '../../../support/mock_list_host.dart' show mockItem;
import '../application/admin_file_fakes.dart' show testNowSeconds;

const ask = 'Q-M-00001';
AdminItem question() => AdminItem(
  id: 'q:$ask',
  kind: 'question',
  seq: 30,
  removed: false,
  fields: {
    'id': ask,
    'question': 'text $ask',
    'answers': ['a', 'b'],
    'conv': 'c1',
  },
);
List<AdminItem> old(bool named) => [
  for (var i = 1; i <= 12; i++)
    saysLine(
      'o$i',
      testNowSeconds - 200 + i * 10,
      text: named && i == 5
          ? 'Please decide $ask\n\n${longText('o5', 4)}'
          : null,
    ),
  question(),
];

final cases =
    <(String, bool, Future<void> Function(WidgetTester, TalkPlaceRig))>[
      (
        'a new message naming the question arrives',
        false,
        (t, r) => r.arrive(t, [
          saysLine(
            'n1',
            testNowSeconds + 10,
            seq: 60,
            text: 'About $ask: one more',
          ),
        ]),
      ),
      (
        'an older message naming the question arrives',
        true,
        (t, r) => r.arrive(t, [
          saysLine(
            'e1',
            testNowSeconds - 195,
            seq: 61,
            text: 'First about $ask',
          ),
        ]),
      ),
      (
        'a plain new message arrives',
        false,
        (t, r) => r.arrive(t, [
          saysLine('n2', testNowSeconds + 10, seq: 62, text: 'plain words'),
        ]),
      ),
      ('the whole list is sent again', true, (t, r) => r.refreshAll(t)),
      (
        'the whole list is sent again, nothing names the question',
        false,
        (t, r) => r.refreshAll(t),
      ),
    ];

void main() {
  setUpAll(loadAppFont);
  for (final (name, named, event) in cases) {
    testWidgets(
      'opened from a question, reading higher up: $name and the line I read stays',
      (t) async {
        final rig = TalkPlaceRig(inTalk);
        await rig.h.openPanels(t);
        await rig.h.addMocks(t, [mockItem('f1', 5, version: 3)]);
        await rig.arrive(t, old(named));
        await rig.h.openTab(t, 'Questions');
        await t.tap(find.text('text $ask'));
        await rig.h.go(t);
        await rig.h.tap(t, 'admin-question-conv-$ask');
        await rig.h.go(t, 40);
        await DragLog(rig, null).drag(t, 500);
        final before = rig.reading(t);
        expect(before, isNotEmpty, reason: 'setup: a message is being read');
        await event(t, rig);
        await rig.h.go(t, 40);
        final moved = movedBy(before, rig.tops(t));
        expect(
          moved.values.every((d) => d.abs() <= 1),
          isTrue,
          reason: 'px moved: $moved',
        );
        await rig.h.close(t);
      },
    );
  }
}

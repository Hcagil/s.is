import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/talk_place_rig.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

List<AdminItem> old() => [
  for (var i = 1; i <= 8; i++) saysLine('o$i', testNowSeconds - 100 + i),
];

AdminItem fresh(int i) => saysLine('n$i', testNowSeconds + 10 * i, seq: 50 + i);

/// Every message in view is where it was, to 1 px.
void sameLine(WidgetTester t, TalkPlaceRig rig, Map<String, double> before) {
  expect(before, isNotEmpty, reason: 'setup: a message is being read');
  final moved = movedBy(before, rig.tops(t));
  expect(
    moved.values.every((d) => d.abs() <= 1),
    isTrue,
    reason: 'px moved: $moved',
  );
}

final Map<String, Future<void> Function(WidgetTester, TalkPlaceRig)> events = {
  'one message arrives': (t, rig) => rig.arrive(t, [fresh(1)]),
  'my own message is confirmed with an answer': (t, rig) => rig.arrive(t, [
    saysLine(
      'own1',
      testNowSeconds + 1,
      from: 'owner',
      text: 'my own words',
      seq: 60,
    ),
    fresh(1),
  ]),
  'three messages arrive together': (t, rig) =>
      rig.arrive(t, [fresh(1), fresh(2), fresh(3)]),
  'three messages arrive one after another': (t, rig) async {
    await rig.arrive(t, [fresh(1)]);
    await rig.arrive(t, [fresh(2)]);
    await rig.arrive(t, [fresh(3)]);
  },
  'the whole list is sent again': (t, rig) => rig.refreshAll(t),
  'the whole list is sent again with a new message': (t, rig) async {
    rig.sent.add(fresh(1));
    await rig.refreshAll(t);
  },
  'my own message is confirmed': (t, rig) => rig.arrive(t, [
    saysLine(
      'own1',
      testNowSeconds + 1,
      from: 'owner',
      text: 'my own words',
      seq: 60,
    ),
  ]),
};

void main() {
  setUpAll(loadAppFont);
  for (final place in [overMock, inTalk]) {
    for (final (where, up) in [
      ('a little up in the newest message', 120.0),
      ('several messages up', 900.0),
    ]) {
      for (final MapEntry(key: name, value: event) in events.entries) {
        testWidgets('$place, reading $where: $name and the line I read stays', (
          t,
        ) async {
          final rig = TalkPlaceRig(place);
          await rig.open(t, old());
          if (name.startsWith('my own')) await rig.h.send(t, 'my own words');
          final log = DragLog(rig, null);
          await log.drag(t, up);
          expect(log.jumps, isEmpty, reason: 'setup: ${log.report}');
          final before = rig.reading(t);
          await event(t, rig);
          sameLine(t, rig, before);
          await rig.h.close(t);
        });
      }
    }

    for (final name in [
      'one message arrives',
      'three messages arrive together',
    ]) {
      testWidgets('$place, at the bottom: $name and the newest is in view', (
        t,
      ) async {
        final rig = TalkPlaceRig(place);
        await rig.open(t, old());
        await events[name]!(t, rig);
        final newest = name == 'one message arrives' ? 'n1' : 'n3';
        final row = rig.rectOf(t, 'admin-msg-$newest');
        expect(row, isNotNull, reason: 'newest message not found');
        expect(
          row!.bottom,
          inInclusiveRange(rig.view(t).bottom - 60, rig.view(t).bottom + 1),
          reason: 'the end of the newest message is just above the message box',
        );
        await rig.h.close(t);
      });
    }
  }
}

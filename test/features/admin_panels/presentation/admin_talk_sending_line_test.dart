import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/delivery_tick.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_answer.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/chat/domain/delivery.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/talk_place_rig.dart';
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

List<AdminItem> old() => [
  for (var i = 1; i <= 8; i++) saysLine('o$i', testNowSeconds - 100 + i),
];

/// The small clock of a message on its way (Q-M-00695, m-2737: the message
/// stands in the chat from the tap on; before, a line said "Sending").
final clock = find.byWidgetPredicate(
  (w) => w is DeliveryTick && w.delivery == Delivery.pending,
);

Future<void> answer(
  WidgetTester t,
  TalkPlaceRig rig, {
  required bool ok,
}) async {
  final up = rig.h.repo.nextUpSeq - 1;
  rig.h.repo.fetchQueue = [
    [
      deltaRow(
        3,
        3,
        cursor: 8,
        // The computer's own row takes the place of the waiting message.
        items: [
          if (ok)
            AdminItem(
              id: 'm:own1',
              kind: 'talk',
              seq: 3,
              removed: false,
              fields: {
                'id': 'own1',
                'at': testNowSeconds + 1,
                'from': 'owner',
                'text': 'my own words',
                'conv': 'c1',
                'aid': rig.h.texts.last['answer_id'],
              },
            ),
        ],
        results: [
          ok ? okResult(1, up) : failResult(1, up, AdminAnswerCode.notOpen),
        ],
      ),
    ],
  ];
  await t.runAsync(
    () => rig.h.container.read(adminPanelsProvider.notifier).refresh(),
  );
  await rig.h.go(t);
}

/// The list stands at its newest end (the newest message and the line under the list are on screen).
void atEnd(WidgetTester t, TalkPlaceRig rig) {
  final p = rig.position(t);
  expect(
    p.pixels - p.minScrollExtent,
    lessThanOrEqualTo(1),
    reason: 'px from the newest end: ${p.pixels}',
  );
}

void main() {
  setUpAll(loadAppFont);
  for (final place in [overMock, inTalk]) {
    for (final ok in [true, false]) {
      for (final up in [120.0, 900.0]) {
        testWidgets(
          '$place, reading $up px up: the computer answers (sent: $ok) and the line I read stays',
          (WidgetTester t) async {
            final rig = TalkPlaceRig(place);
            await rig.open(t, old());
            await rig.h.send(t, 'my own words');
            expect(clock, findsOneWidget);
            await DragLog(rig, null).drag(t, up);
            // 900 px up the message with the clock is off the screen.
            if (up < 500) expect(clock, findsOneWidget);
            final before = rig.reading(t);
            expect(before, isNotEmpty);
            await answer(t, rig, ok: ok);
            expect(clock, findsNothing);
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
      testWidgets(
        '$place, at the end: the computer answers (sent: $ok) and the newest stays in view',
        (WidgetTester t) async {
          final rig = TalkPlaceRig(place);
          await rig.open(t, old());
          await rig.h.send(t, 'my own words');
          expect(clock, findsOneWidget);
          atEnd(t, rig);
          await answer(t, rig, ok: ok);
          expect(clock, findsNothing);
          atEnd(t, rig);
          await rig.h.close(t);
        },
      );
    }
    testWidgets(
      '$place, reading higher up: pressing Send brings me to the end before any answer',
      (WidgetTester t) async {
        final rig = TalkPlaceRig(place);
        await rig.open(t, old());
        await DragLog(rig, null).drag(t, 900);
        expect(
          rig.position(t).pixels - rig.position(t).minScrollExtent,
          greaterThan(300),
          reason: 'setup: away from the end',
        );
        await rig.h.send(t, 'my own words');
        expect(clock, findsOneWidget);
        atEnd(t, rig);
        await rig.h.close(t);
      },
    );
  }
}

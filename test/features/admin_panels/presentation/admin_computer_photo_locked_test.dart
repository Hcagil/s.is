import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/talk_picker_host.dart';
import '../application/admin_fakes.dart';
import 'admin_talk_computer_photo_test.dart'
    show card, fileRow, photoItem, picture, realPng;

const tile = ValueKey('admin-conv-tile-c1');

/// Leaves every panel; home stays.
Future<void> leave(WidgetTester t, TalkPickerHost h) async {
  t
      .state<NavigatorState>(find.byType(Navigator).first)
      .popUntil((r) => r.isFirst);
  await h.go(t, 40);
}

void main() {
  for (final again in [false, true]) {
    for (final photo in [true, false]) {
      final what = photo ? 'a photo' : 'a PDF';
      final when = again ? 'locked again' : 'not unlocked yet';
      testWidgets(
        '$what arrives, panels $when: fetched, not shown or opened until the unlock',
        (WidgetTester t) async {
          final h = TalkPickerHost();
          final name = photo ? 'shot.png' : 'Plan.pdf';
          h.transfer.receiveResult = Ok(await realPng(t, h, name: name));
          final item = photo
              ? photoItem()
              : photoItem(
                  name: name,
                  mime: 'application/pdf',
                  media: 'file',
                  w: null,
                  h: null,
                  caption: null,
                );
          final panels = h.container.read(adminPanelsProvider.notifier);
          if (again) {
            await h.open(t);
          } else {
            await h.home(t);
          }
          h.unlock.result = AdminUnlockResult.cancelled;
          if (again) panels.lock();
          await h.go(t);
          h.repo.fetchQueue = [
            [
              snapRow(
                2,
                2,
                snapId: 's2',
                cursor: 6,
                items: h.items,
                files: [item],
              ),
            ],
          ];
          panels.startBackground();
          await h.go(t, 40);
          expect(h.repo.fetchQueue, isEmpty, reason: 'setup: it arrived');
          expect(h.transfer.receives, hasLength(1), reason: 'fetched');
          expect(card, findsNothing, reason: 'not shown while locked');
          expect(find.byKey(tile), findsNothing, reason: 'no way to it');

          await leave(t, h);
          final asked = h.unlock.calls;
          await t.tap(find.byKey(const ValueKey('base-open')));
          await h.go(t, 40);
          expect(h.unlock.calls, asked + 1, reason: 'setup: unlock refused');
          expect(
            find.byKey(const ValueKey('admin-bottom-bar')),
            findsNothing,
            reason: 'no panel opens after a refusal',
          );
          expect(card, findsNothing, reason: 'not shown after a refusal');
          expect(find.byKey(tile), findsNothing, reason: 'still no way to it');

          await leave(t, h);
          h.unlock.result = AdminUnlockResult.ok;
          await h.enter(t);
          await h.go(t, 40);
          expect(
            photo ? picture : fileRow,
            findsOneWidget,
            reason: 'shown after the unlock',
          );
          expect(h.transfer.receives, hasLength(1), reason: 'fetched once');
          await h.close(t);
        },
      );
    }
  }
}

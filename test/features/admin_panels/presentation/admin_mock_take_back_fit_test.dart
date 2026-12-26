import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

const notSent = 'Not sent. The approval still counts.';

/// The Mock tab on a phone 360 wide, letters [scale] times as big.
Future<TakeBackHost> narrow(
  WidgetTester t,
  double scale,
  Brightness look,
) async {
  final h = TakeBackHost(brightness: look);
  await h.start(t);
  t.view.physicalSize = const Size(360, 740);
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await h.go(t);
  return h;
}

/// [f] is on the screen from left to right and none of its words is cut.
void whole(WidgetTester t, Finder f) {
  expect(t.takeException(), isNull, reason: 'no overflow');
  final box = t.getRect(f);
  expect(box.left, greaterThanOrEqualTo(0));
  expect(box.right, lessThanOrEqualTo(360));
  for (final e
      in find.descendant(of: f, matching: find.byType(RichText)).evaluate()) {
    expect(
      (e.renderObject! as RenderParagraph).didExceedMaxLines,
      isFalse,
      reason: 'every word is shown',
    );
  }
}

/// The words of the bar and its button stand beside or under each other.
void apart(WidgetTester t, String words, Finder button) {
  expect(
    t.getRect(barSays(words)).deflate(0.5).overlaps(t.getRect(button)),
    isFalse,
  );
  expect(button.hitTestable(), findsOneWidget);
}

void main() {
  setUpAll(loadAppFont);
  for (final scale in [1.0, 2.0]) {
    for (final look in Brightness.values) {
      final on = '360 px, ${look.name}, letters x$scale';
      testWidgets('$on: the bar with Undo', (WidgetTester t) async {
        final h = await narrow(t, scale, look);
        await h.approve(t, 'f1');
        whole(t, undoBar);
        apart(t, 'Approved', undoButton);
        await h.close(t);
      });

      testWidgets('$on: the bar with Not sent and Try again', (
        WidgetTester t,
      ) async {
        final h = await narrow(t, scale, look);
        await h.approve(t, 'f1');
        h.repo.sendResult = const Err(NetworkFailure('x'));
        await h.press(t, undoButton);
        whole(t, undoBar);
        apart(t, notSent, retryButton);
        await h.close(t);
      });

      testWidgets('$on: the sheet and the shipping line', (
        WidgetTester t,
      ) async {
        final h = await narrow(t, scale, look);
        await h.dashboard(
          t,
          approved: listed([(5, 3), (7, 1)]),
          shipping: {'7': 1},
        );
        await h.press(t, approvedChip);
        whole(t, mockRow('f1'));
        whole(t, mockRow('f2'));
        whole(t, shippingOn('f2'));
        await h.press(t, menuOf('f1'));
        whole(t, takeBackItem);
        expect(takeBackItem.hitTestable(), findsOneWidget);
        await h.close(t);
      });

      testWidgets(
        '$on: in the chat with the keyboard open the bar covers no box and no button',
        (WidgetTester t) async {
          final h = await narrow(t, scale, look);
          await h.openTab(t, 'Talk');
          await h.tap(t, 'admin-conv-tile-c1');
          await h.tap(t, 'admin-mock-open-f1');
          await h.tap(t, 'admin-preview-approve');
          t.view.viewInsets = const FakeViewPadding(bottom: 300);
          await h.go(t, 10);
          whole(t, undoBar);
          apart(t, 'Approved', undoButton);
          final bar = t.getRect(undoBar);
          final box = t.getRect(k('admin-talk-input'));
          expect(
            box.bottom,
            lessThanOrEqualTo(440),
            reason: 'the box is above the keyboard',
          );
          expect(bar.bottom, lessThanOrEqualTo(box.top + 0.5));
          expect(
            bar.top,
            greaterThanOrEqualTo(t.getRect(k('admin-talk-back')).bottom - 0.5),
          );
          await h.close(t);
        },
      );
    }
  }
}

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Scrollable;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_list_host.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

const longName = 'The longest name a mock can have, sixty characters in total.';

/// The chat of a mock with 30 messages in the half sheet, on a screen of [size]
/// with letters [scale] times as big, then a keyboard [keyboard] high.
Future<MockListHost> openChat(
  WidgetTester t,
  Size size,
  double scale,
  double keyboard,
) async {
  final h = MockListHost();
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f1', 5, name: longName, version: 3)]);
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
    ],
  );
  await h.openTab(t, 'Mock');
  t.view.physicalSize = size;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await h.go(t);
  await t.ensureVisible(k('admin-mock-f1'));
  await h.go(t);
  await h.openMockChat(t, 'f1');
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  await h.go(t);
  return h;
}

final last = find.textContaining('text m30');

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

  // Test A. On the smallest screen with letters x2 there is no room for a
  // whole message, so there only the box is checked.
  for (final (name, size, scale, keyboard, readable) in [
    ('320 x 640', const Size(320, 640), 1.0, 260.0, true),
    ('320 x 640', const Size(320, 640), 2.0, 260.0, false),
    ('411 x 891', const Size(411, 891), 1.0, 320.0, true),
    ('411 x 891', const Size(411, 891), 2.0, 320.0, true),
    // sideways: a known limit, only the box is checked
    ('640 x 320', const Size(640, 320), 1.0, 170.0, false),
  ]) {
    testWidgets('keyboard open, $name, letters x$scale', (t) async {
      final h = await openChat(t, size, scale, keyboard);
      expect(t.takeException(), isNull, reason: 'no overflow');
      expect(aboutChip, findsOneWidget);
      expect(
        t.getBottomLeft(k('admin-talk-input')).dy,
        lessThanOrEqualTo(size.height - keyboard),
        reason: 'the box is above the keyboard',
      );
      if (readable) {
        expect(last.hitTestable(), findsOneWidget, reason: 'readable');
        expect(
          t.getBottomLeft(last).dy,
          lessThanOrEqualTo(t.getTopLeft(aboutChip).dy),
          reason: 'not behind the chip',
        );
      }
      await h.close(t);
    });
  }

  // Test B. On its side without a keyboard, letters x$scale: box and last message show.
  for (final scale in [1.0, 2.0]) {
    testWidgets('on its side without a keyboard, letters x$scale', (t) async {
      final h = await openChat(t, const Size(640, 320), scale, 0);
      expect(t.takeException(), isNull, reason: 'no overflow');
      expect(
        t.getBottomLeft(k('admin-talk-input')).dy,
        lessThanOrEqualTo(320),
        reason: 'box stays above bottom',
      );
      expect(k('admin-talk-send').hitTestable(), findsOneWidget);
      expect(k('admin-talk-input').hitTestable(), findsOneWidget);
      if (scale == 1.0) {
        expect(last.hitTestable(), findsOneWidget, reason: 'readable');
      } else {
        expect(find.byType(Scrollable), findsWidgets);
        await t.drag(find.byType(Scrollable).last, const Offset(0, -100));
        await h.go(t);
        expect(t.takeException(), isNull);
      }
      await h.close(t);
    });
  }

  testWidgets('320 wide: nothing overlaps and the box can be used', (t) async {
    final h = await openChat(t, const Size(320, 640), 1, 0);
    expect(t.takeException(), isNull, reason: 'no overflow');
    expect(k('admin-talk-input').hitTestable(), findsOneWidget);
    expect(k('admin-talk-send').hitTestable(), findsOneWidget);
    expect(
      t
          .getRect(k('admin-talk-input'))
          .overlaps(t.getRect(k('admin-talk-send'))),
      isFalse,
    );
    expect(
      t.getBottomLeft(aboutChip).dy,
      lessThanOrEqualTo(t.getTopLeft(k('admin-talk-input')).dy + 1),
    );
    await h.close(t);
  });

  // Test C. The chip takes little room: the message box stays low.
  testWidgets('the chip takes little room: the message box stays low', (
    t,
  ) async {
    final h = await openChat(t, const Size(320, 640), 1, 0);
    final room =
        t.getTopLeft(k('admin-talk-input')).dy - t.getTopLeft(aboutChip).dy;
    expect(room, lessThanOrEqualTo(44), reason: 'box stays low');
    await h.close(t);
  });
}

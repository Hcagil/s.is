import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';

import '../../../support/mock_list_host.dart';
import '../application/admin_file_fakes.dart' show testNowSeconds;

/// The Talk conversation with 30 messages, not over a mock, on a screen of
/// [size] with a keyboard [keyboard] high.
Future<MockListHost> openTalk(
  WidgetTester t,
  Size size,
  double keyboard,
) async {
  final h = MockListHost();
  await h.openPanels(t);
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
  await h.openTab(t, 'Talk');
  await h.tap(t, 'admin-conv-tile-c1');
  expect(
    k('admin-talk-input'),
    findsOneWidget,
    reason: 'setup: the conversation is open',
  );
  expect(k('admin-preview-chat'), findsNothing);
  t.view.physicalSize = size;
  await h.go(t);
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  await h.go(t);
  return h;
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
    testWidgets(
      'Talk, $name: the message box is above the keyboard and nothing overflows',
      (t) async {
        final h = await openTalk(t, size, keyboard);
        final error = t.takeException(); // taken first, checked last
        final box = t.getRect(k('admin-talk-input'));
        await h.close(t);
        expect(
          box.bottom,
          lessThanOrEqualTo(size.height - keyboard),
          reason: 'the box is above the keyboard',
        );
        expect(
          box.top,
          greaterThanOrEqualTo(0),
          reason: 'the box is on the screen',
        );
        expect(error, isNull, reason: 'nothing overflows');
      },
    );
  }
}

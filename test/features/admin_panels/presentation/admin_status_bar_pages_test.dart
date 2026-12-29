import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/admin_open_pages.dart';
import '../../../support/talk_picker_host.dart';
import '../../../support/mock_list_host.dart';
import '../../../support/page_walk.dart' show loadAppFonts;

Future<void> clockReads(WidgetTester t, String where) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  final lum = await _averageLuminance(t, 8, 40, 8, 100);
  debugPrint();
  expect(
    SystemChrome.latestStyle?.statusBarIconBrightness,
    lum > 0.4 ? Brightness.dark : Brightness.light,
    reason: 'the clock on $where',
  );
}

Future<double> _averageLuminance(
  WidgetTester t,
  int yStart,
  int yEnd,
  int xStart,
  int xEnd,
) async {
  final bytes = await t.runAsync(() async {
    final image = await captureImage(t.element(find.byType(MaterialApp)));
    final d = await image.toByteData();
    return (d!, image.width);
  });
  final data = bytes!.$1;
  final width = bytes!.$2;
  double sum = 0;
  int count = 0;
  for (int y = yStart; y < yEnd; y++) {
    for (int x = xStart; x < xEnd; x++) {
      final offset = (y * width + x) * 4;
      final r = data.getUint8(offset);
      final g = data.getUint8(offset + 1);
      final b = data.getUint8(offset + 2);
      final luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
      sum += luminance;
      count++;
    }
  }
  return sum / count;
}

void seed(WidgetTester t, Brightness b) {
  t.view.padding = const FakeViewPadding(top: 96);
  addTearDown(t.view.resetPadding);
  SystemChrome.setSystemUIOverlayStyle(
    b == Brightness.light
        ? SystemUiOverlayStyle.dark
        : SystemUiOverlayStyle.light,
  );
}

void main() {
  setUpAll(loadAppFonts);
  for (final b in Brightness.values) {
    testWidgets('Mocks list, ${b.name} mode: the clock is readable', (t) async {
      final h = MockListHost(brightness: b);
      seed(t, b);
      await h.openPanels(t);
      await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
      await h.openTab(t, 'Mock');
      expect(
        find.byKey(const ValueKey('admin-mock-f1')),
        findsOneWidget,
        reason: 'setup: the list is shown',
      );
      await clockReads(t, 'the Mocks list');
      await h.close(t);
    });

    for (final name in [
      'photo grid',
      'caption page',
      'video review',
      'big computer photo',
    ]) {
      testWidgets('$name, ${b.name} mode: the clock is readable', (t) async {
        final h = TalkPickerHost(brightness: b);
        seed(t, b);
        await h.open(t);
        await openPages[name]!.show(t, h);
        expect(
          openPages[name]!.mark,
          findsWidgets,
          reason: 'setup: the page is shown',
        );
        await clockReads(t, name);
        await h.close(t);
      });
    }
  }
}

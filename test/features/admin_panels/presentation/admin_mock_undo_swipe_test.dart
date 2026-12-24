import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../support/mock_list_host.dart';
import '../../../support/take_back_host.dart';

Future<TakeBackHost> barUp(WidgetTester t) async {
  final h = TakeBackHost();
  await h.start(t);
  await h.openMock(t, 'f1');
  await t.tap(k('admin-preview-approve'));
  for (var i = 0; i < 100 && undoBar.evaluate().isEmpty; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
    await t.pump(const Duration(milliseconds: 20));
  }
  expect(undoBar, findsOneWidget);
  return h;
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  // (a) swipe variations
  for (final o in [
    const Offset(-300, 0),
    const Offset(300, 0),
    const Offset(0, -300),
    const Offset(0, 300)
  ]) {
    for (final dx in [2.0, 12.0, 60.0]) {
      testWidgets('swipe $o from $dx of the bar: it stays and Undo works',
          (WidgetTester t) async {
        final h = await barUp(t);
        final r = t.getRect(undoBar);
        await t.dragFrom(Offset(r.left + dx, r.center.dy), o);
        await settle(t);
        expect(k('admin-panel-5'), findsOneWidget);
        expect(undoBar, findsOneWidget);
        await h.press(t, undoButton);
        expect(h.lines.last,
            'Approval taken back: Mock-M-00005 version 3');
        await h.close(t);
      });
    }
  }

  // (b) fast swipe right
  testWidgets('a fast swipe right on the bar: it stays', (WidgetTester t) async {
    final h = await barUp(t);
    final r = t.getRect(undoBar);
    await t.flingFrom(
        Offset(r.left + 12, r.center.dy),
        const Offset(200, 0),
        2000);
    await settle(t);
    expect(k('admin-panel-5'), findsOneWidget);
    expect(undoBar, findsOneWidget);
    await h.close(t);
  });

  // (c) swipe right beside the bar
  testWidgets('a swipe right beside the bar leaves the page and ends the bar',
      (WidgetTester t) async {
    final h = await barUp(t);
    final before = List<String>.from(h.lines);
    await t.dragFrom(
        Offset(12, t.getRect(undoBar).top - 120),
        const Offset(300, 0));
    await settle(t);
    expect(k('admin-panel-5'), findsNothing);
    expect(undoBar, findsNothing);
    expect(h.lines, before);
    await h.close(t);
  });
}

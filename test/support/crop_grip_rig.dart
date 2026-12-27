import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/presentation/crop_painters.dart';
import 'package:sis/features/chat/presentation/free_crop_screen.dart';
import 'package:sis/l10n/app_localizations.dart';

import 'chat_launcher.dart' show phoneView;
import 'crop_fakes.dart';

/// What one drag took hold of.
enum Hold {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  left,
  top,
  right,
  bottom,
  whole,
  nothing,
  photo,
  closed,
  other,
}

Finder _key(String k) => find.byKey(ValueKey(k));

Future<PickedImage> gripPhoto(int w, int h) async => PickedImage(
  bytes: await png(w, h),
  contentType: 'image/png',
  extension: 'png',
);

Rect photoRect(WidgetTester t) => t.getRect(_key('crop-free-photo'));

Rect areaRect(WidgetTester t) => t.getRect(_key('crop-free-area'));

/// The whole screen of the phone.
Rect screenRect(WidgetTester t) =>
    Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio);

/// The frame on screen: the painter's frame is in the painter's own space.
Rect frameRect(WidgetTester t) {
  final paint = t.widget<CustomPaint>(_key('crop-free-frame'));
  return (paint.painter! as CropFramePainter).frame.shift(
    t.getTopLeft(_key('crop-free-frame')),
  );
}

/// The crop screen, opened the way the app opens it, on a phone-sized view.
Future<void> openGrip(
  WidgetTester t,
  PickedImage source, {
  double letters = 1,
}) async {
  phoneView(t);
  t.platformDispatcher.textScaleFactorTestValue = letters;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  await t.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [photoCropRendererProvider.overrideWithValue(RendererFake())],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: sisTheme(Brightness.light),
        home: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => openFreeCropScreen(context, source),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(_key('open'));
  await t.pump();
  // The real image decode runs outside fake time.
  for (var i = 0; i < 5; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.pumpAndSettle();
  expect(
    _key('crop-free-frame'),
    findsOneWidget,
    reason: 'setup: the crop screen is open',
  );
}

/// Drags the finger from [from] by [by] in ten steps and lets go.
Future<void> dragFrom(WidgetTester t, Offset from, Offset by) async {
  final g = await t.startGesture(from);
  await t.pump(const Duration(milliseconds: 20));
  for (var i = 0; i < 10; i++) {
    await g.moveBy(by / 10);
    await t.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await t.pumpAndSettle();
}

/// What changed: the frame [f0] -> [f1], the photo [p0] -> [p1].
Hold holdOf(Rect f0, Rect f1, Rect p0, Rect p1) {
  bool moved(double a, double b) => (a - b).abs() > 1;
  if (moved(p0.left, p1.left) ||
      moved(p0.top, p1.top) ||
      moved(p0.right, p1.right) ||
      moved(p0.bottom, p1.bottom)) {
    return Hold.photo;
  }
  return switch ((
    moved(f0.left, f1.left),
    moved(f0.top, f1.top),
    moved(f0.right, f1.right),
    moved(f0.bottom, f1.bottom),
  )) {
    (false, false, false, false) => Hold.nothing,
    (true, true, true, true) => Hold.whole,
    (true, true, false, false) => Hold.topLeft,
    (false, true, true, false) => Hold.topRight,
    (true, false, false, true) => Hold.bottomLeft,
    (false, false, true, true) => Hold.bottomRight,
    (true, false, false, false) => Hold.left,
    (false, true, false, false) => Hold.top,
    (false, false, true, false) => Hold.right,
    (false, false, false, true) => Hold.bottom,
    _ => Hold.other,
  };
}

/// Puts a finger down at [from], drags by [by], lets go, and tells what moved.
/// The frame stays where the drag left it.
Future<Hold> holdAt(WidgetTester t, Offset from, Offset by) async {
  final f0 = frameRect(t);
  final p0 = photoRect(t);
  await dragFrom(t, from, by);
  if (_key('crop-free-frame').evaluate().isEmpty) {
    return Hold.closed;
  }
  return holdOf(f0, frameRect(t), p0, photoRect(t));
}

/// Sizes the frame to [want] by two corners, each caught 10 dp inside.
Future<void> sizeTo(WidgetTester t, Rect want) async {
  final f = frameRect(t);
  await dragFrom(t, f.topLeft + const Offset(10, 10), want.topLeft - f.topLeft);
  final g = frameRect(t);
  await dragFrom(
    t,
    g.bottomRight - const Offset(10, 10),
    want.bottomRight - g.bottomRight,
  );
  final h = frameRect(t);
  final off =
      (h.topLeft - want.topLeft).distance +
      (h.bottomRight - want.bottomRight).distance;
  expect(off, lessThan(4), reason: 'setup: the frame is $h, wanted $want');
}

// test/features/chat/attachment_preview_to_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sis/app/theme.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/gallery.dart';
import 'package:sis/features/chat/presentation/attachment_preview_page.dart';
import 'package:sis/features/chat/presentation/photo_ticks.dart';
import 'package:sis/l10n/app_localizations.dart';

import '../../support/fakes.dart';

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> frames(WidgetTester t, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  const viewSize = Size(390, 844);
  const devicePixelRatio = 1.0;

  Future<void> buildApp(
    WidgetTester t,
    Brightness brightness,
    String? to, {
    double scale = 1.0,
  }) async {
    t.view.physicalSize = viewSize;
    t.view.devicePixelRatio = devicePixelRatio;
    addTearDown(t.view.reset);
    await t.pumpWidget(const SizedBox());
    final gallery = GalleryFake()
      ..photos = const [GalleryPhoto('p0'), GalleryPhoto('p1')];
    gallery.thumbnails['p0'] = photoPng;
    gallery.thumbnails['p1'] = photoPng;

    await t.pumpWidget(
      ProviderScope(
        overrides: [galleryProvider.overrideWithValue(gallery)],
        child: MaterialApp(
          theme: sisTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  key: const ValueKey('open-preview'),
                  onPressed: () => showAttachmentPreview(
                    context,
                    photos: gallery.photos,
                    picked: PhotoTicks(),
                    initial: 0,
                    caption: '',
                    to: to,
                  ),
                  child: const Text('Open Preview'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await t.pumpAndSettle();
    await t.tap(key('open-preview'));
    await frames(t);
  }

  testWidgets('P1: to == null shows no preview-to line', (
    WidgetTester t,
  ) async {
    await buildApp(t, Brightness.light, null);
    expect(key('preview-to'), findsNothing);
    expect(find.textContaining('To: '), findsNothing);
  });

  testWidgets('P2: count left aligned when to == null', (WidgetTester t) async {
    await buildApp(t, Brightness.light, null);
    final countRect = t.getRect(key('preview-count'));
    expect(countRect.left, lessThan(viewSize.width / 4));
  });

  testWidgets('P3: to shows exact string', (WidgetTester t) async {
    const toText = 'To: Printing';
    await buildApp(t, Brightness.light, toText);
    final toFinder = key('preview-to');
    expect(toFinder, findsOneWidget);
    final textWidget = t.widget<Text>(toFinder);
    expect(textWidget.data, equals(toText));
    final countRect = t.getRect(key('preview-count'));
    final toRect = t.getRect(toFinder);
    expect(toRect.top, greaterThanOrEqualTo(countRect.bottom - 1));
  });

  testWidgets('P4: long to string is ellipsized', (WidgetTester t) async {
    final longName = List.filled(10, 'Very long conversation name ').join();
    final toText = 'To: $longName';
    await buildApp(t, Brightness.light, toText);
    final toFinder = key('preview-to');
    final textWidget = t.widget<Text>(toFinder);
    expect(textWidget.maxLines, equals(1));
    expect(textWidget.overflow, equals(TextOverflow.ellipsis));
    final rect = t.getRect(toFinder);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(viewSize.width));
  });

  testWidgets('P5: contrast and style for light and dark', (
    WidgetTester t,
  ) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await buildApp(t, brightness, 'To: Test');
      final toFinder = key('preview-to');
      expect(toFinder, findsOneWidget);
      final textWidget = t.widget<Text>(toFinder);
      final element = t.element(toFinder);
      final mergedStyle = DefaultTextStyle.of(element).style
          .merge(textWidget.style);
      final textColor = mergedStyle.color ?? Colors.black;
      final bgColor = Theme.of(element).scaffoldBackgroundColor;
      final l1 = textColor.computeLuminance();
      final l2 = bgColor.computeLuminance();
      final contrast = (l1 > l2
          ? (l1 + 0.05) / (l2 + 0.05)
          : (l2 + 0.05) / (l1 + 0.05));
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('P6: long-name test with scale 2.0', (WidgetTester t) async {
    final longName = List.filled(10, 'Very long conversation name ').join();
    final toText = 'To: $longName';
    await buildApp(t, Brightness.light, toText, scale: 2.0);
    final toFinder = key('preview-to');
    final textWidget = t.widget<Text>(toFinder);
    expect(textWidget.maxLines, equals(1));
    expect(textWidget.overflow, equals(TextOverflow.ellipsis));
    final rect = t.getRect(toFinder);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(viewSize.width));
    expect(t.takeException(), isNull);
  });
}

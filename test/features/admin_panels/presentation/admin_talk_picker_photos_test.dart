import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/gallery.dart';

import '../../../support/attach_flow.dart' show tick;
import '../../../support/fakes.dart' show photoPng, pngBytes;
import '../../../support/talk_picker_host.dart';

Finder k(String key) => find.byKey(ValueKey(key));

/// A photo whose last byte is [i], so a test can tell which one was sent.
PickedImage photo(int i) => PickedImage(
  bytes: Uint8List.fromList([...photoPng, i]),
  contentType: 'image/jpeg',
  extension: 'jpg',
  preview: pngBytes,
);
List<int?> sentPhotos(TalkPickerHost h) => [
  for (final a in h.transfer.asks) a.bytes?.last,
];

/// Waits until [done], in real time, at most 30 s: loading and sending take real time.
Future<void> until(WidgetTester t, bool Function() done) async {
  final sw = Stopwatch()..start();
  while (!done() && sw.elapsed < const Duration(seconds: 30)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 1));
  }
}

void main() {
  testWidgets('point 1: the paperclip sits left of the message box', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    expect(
      t.getCenter(k('admin-talk-attach')).dx <
          t.getCenter(k('admin-talk-input')).dx,
      isTrue,
    );
    await h.close(t);
  });

  testWidgets(
    'point 2: the paperclip opens the attach card with Photo, Video and File only',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await h.tap(t, 'admin-talk-attach');
      expect(find.byKey(ValueKey('attach-menu')), findsOneWidget);
      expect(find.byKey(ValueKey('attach-photo')), findsOneWidget);
      expect(find.byKey(ValueKey('attach-video')), findsOneWidget);
      expect(find.byKey(ValueKey('attach-file')), findsOneWidget);
      expect(find.byKey(ValueKey('attach-poll')), findsNothing);
      expect(find.byKey(ValueKey('attach-contact')), findsNothing);
      expect(find.byKey(ValueKey('attach-location')), findsNothing);
      expect(find.byKey(ValueKey('grey-att_tvoice')), findsNothing);
      expect(h.fileMessages, isEmpty);
      await h.close(t);
    },
  );

  testWidgets('point 3: Photo opens the photo grid with camera and Gallery', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    await h.clip(t, 'attach-photo');
    expect(find.byKey(ValueKey('sheet-camera')), findsOneWidget);
    expect(find.byKey(ValueKey('sheet-from-app')), findsOneWidget);
    expect(find.byKey(ValueKey('sheet-photo-p0')), findsOneWidget);
    await h.close(t);
  });

  testWidgets('point 3: limited access shows Allow more', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.gallery.access = GalleryAccess.limited;
    h.gallery.allowed = {'p0'};
    await h.open(t);
    await h.clip(t, 'attach-photo');
    expect(find.byKey(ValueKey('sheet-allow-more')), findsOneWidget);
    expect(find.byKey(ValueKey('sheet-photo-p1')), findsNothing);
    await h.close(t);
  });

  testWidgets('point 3: no access shows the permission screen of the chat', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.gallery.access = GalleryAccess.denied;
    await h.open(t);
    await h.clip(t, 'attach-photo');
    expect(find.byKey(ValueKey('sheet-allow')), findsOneWidget);
    expect(find.byKey(ValueKey('sheet-photo-p0')), findsNothing);
    await h.close(t);
  });

  testWidgets('point 4: the 11th tick is refused, the 10 go', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost(photoIds: [for (var i = 0; i < 11; i++) 'p$i']);
    await h.open(t);
    await h.clip(t, 'attach-photo');
    await tick(t, [for (var i = 0; i < 11; i++) 'p$i']);
    await h.go(t, 2);
    expect(find.text('You can send up to 10 photos at once.'), findsOneWidget);
    await h.go(t, 100);
    await h.tap(t, 'sheet-send');
    await h.go(t, 40);
    expect(h.fileMessages, hasLength(10));
    await h.close(t);
  });

  testWidgets('point 4: Gallery gives 12, the first 10 go with the notice', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.picker.offered = [for (var i = 0; i < 12; i++) photo(i)];
    await h.open(t);
    await h.clip(t, 'attach-photo');
    await h.tap(t, 'sheet-from-app');
    await h.go(t, 20);
    await until(
      t,
      () =>
          h.fileMessages.length >= 10 &&
          find
              .text('Only the first 10 photos were sent.')
              .evaluate()
              .isNotEmpty,
    );
    await h.go(t, 5);
    expect(sentPhotos(h), [for (var i = 0; i < 10; i++) i]);
    expect(h.fileMessages, hasLength(10));
    expect(find.text('Only the first 10 photos were sent.'), findsOneWidget);
    await h.close(t);
  });

  testWidgets('point 4: Gallery gives exactly 10, no notice', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.picker.offered = [for (var i = 0; i < 10; i++) photo(i)];
    await h.open(t);
    await h.clip(t, 'attach-photo');
    await h.tap(t, 'sheet-from-app');
    await h.go(t, 20);
    expect(sentPhotos(h), [for (var i = 0; i < 10; i++) i]);
    expect(h.fileMessages, hasLength(10));
    expect(find.text('Only the first 10 photos were sent.'), findsNothing);
    await h.close(t);
  });

  testWidgets('point 6: ticked photos go in tick order, one message each', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    h.gallery.loadResults['p0'] = photo(0);
    h.gallery.loadResults['p1'] = photo(1);
    h.gallery.loadResults['p2'] = photo(2);
    await h.open(t);
    await h.clip(t, 'attach-photo');
    await tick(t, ['p2', 'p0', 'p1']);
    await h.tap(t, 'sheet-send');
    expect(sentPhotos(h), [2, 0, 1]);
    expect(h.fileMessages, hasLength(3));
    expect({for (final m in h.fileMessages) m['fileId']}, hasLength(3));
    await h.close(t);
  });

  testWidgets(
    'point 8: a photo that cannot be opened is named, the others go',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      h.gallery.loadResults['p0'] = photo(0);
      h.gallery.loadResults['p1'] = null;
      h.gallery.loadResults['p2'] = photo(2);
      await h.open(t);
      await h.clip(t, 'attach-photo');
      await tick(t, ['p0', 'p1', 'p2']);
      await h.tap(t, 'sheet-send');
      await until(
        t,
        () =>
            h.fileMessages.length >= 2 &&
            find.text('Some photos could not be opened.').evaluate().isNotEmpty,
      );
      await h.go(t, 5);
      expect(sentPhotos(h), [0, 2]);
      expect(find.text('Some photos could not be opened.'), findsOneWidget);
      await h.close(t);
    },
  );

  for (final where in ['card', 'grid', 'big view']) {
    testWidgets(
      'point 13: back from the $where sends nothing and keeps the text',
      (WidgetTester t) async {
        final h = TalkPickerHost();
        await h.open(t);
        await h.type(t, 'Keep me');
        await h.tap(t, 'admin-talk-attach');
        if (where != 'card') {
          await h.tap(t, 'attach-photo');
        }
        if (where == 'big view') {
          await h.tap(t, 'sheet-photo-p0');
          expect(k('preview-page'), findsOneWidget);
        }
        final times = where == 'big view' ? 2 : 1;
        for (var i = 0; i < times; i++) {
          await t.binding.handlePopRoute();
          await h.go(t);
        }
        expect(h.fileMessages, isEmpty);
        expect(h.transfer.asks, isEmpty);
        expect(h.box(t), 'Keep me');
        await h.close(t);
      },
    );
  }
}

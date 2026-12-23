import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../../support/attach_flow.dart' show previewCaption, tick;
import '../../../support/fakes.dart' show photoPng, pngBytes;
import '../../../support/talk_picker_host.dart';

Finder k(String key) => find.byKey(ValueKey(key));
PickedImage photo(int i) => PickedImage(
  bytes: Uint8List.fromList([...photoPng, i]),
  contentType: 'image/jpeg',
  extension: 'jpg',
  preview: pngBytes,
);
List<Object?> captions(TalkPickerHost h) => [
  for (final m in h.fileMessages) m['caption'],
];

void main() {
  testWidgets(
    'point 5: typed text goes with the first photo only and leaves the box',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await h.type(t, 'Look here');
      await h.clip(t, 'attach-photo');
      await tick(t, ['p1', 'p0']);
      await h.tap(t, 'sheet-send');
      expect(captions(h), ['Look here', null]);
      expect(h.box(t), '');
      await h.close(t);
    },
  );

  testWidgets(
    'point 5: typed text fills the caption box of the big view; the edited caption is sent',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await h.type(t, 'Look here');
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-photo-p0');
      expect(previewCaption(t), 'Look here');
      await t.enterText(k('preview-caption'), 'Better words');
      await t.pump();
      await h.tap(t, 'preview-send');
      expect(captions(h), ['Better words']);
      expect(h.box(t), '');
      await h.close(t);
    },
  );

  testWidgets('point 5: no text, no caption', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0']);
    await h.tap(t, 'sheet-send');
    expect(captions(h), [null]);
    await h.close(t);
  });

  testWidgets('point 5: a caption of 3000 characters arrives whole', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    final text = 'a' * 3000;
    await h.type(t, text);
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0']);
    await h.tap(t, 'sheet-send');
    expect(captions(h), [text]);
    await h.close(t);
  });

  testWidgets('point 5: the caption box takes 3000 characters, not 3001', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    await h.clip(t, 'attach-photo');
    await h.tap(t, 'sheet-photo-p0');
    await t.enterText(k('preview-caption'), 'a' * 3001);
    await t.pump();
    expect(previewCaption(t).length, 3000);
    await h.close(t);
  });

  testWidgets('point 5: the caption shows under the card in Talk', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    await h.type(t, 'Under the card');
    await h.clip(t, 'attach-photo');
    await tick(t, ['p0']);
    await h.tap(t, 'sheet-send');
    final card = find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> &&
          key.value.startsWith('admin-file-bubble-');
    });
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('Under the card')),
      findsOneWidget,
    );
    await h.close(t);
  });

  testWidgets('point 7: the camera photo takes the typed text as caption', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    h.picker.shot = photo(7);
    await h.type(t, 'From the camera');
    await h.clip(t, 'attach-photo');
    await h.tap(t, 'sheet-camera');
    await h.go(t);
    expect(h.picker.cameraCalls, 1);
    expect(captions(h), ['From the camera']);
    expect(h.box(t), '');
    await h.close(t);
  });

  testWidgets(
    'point 7: a camera that fails says so, sends nothing and keeps the text',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      h.picker.noCamera = true;
      await h.type(t, 'Keep me');
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-camera');
      expect(find.text('The camera could not take a photo.'), findsOneWidget);
      expect(h.fileMessages, isEmpty);
      await h.go(t, 100);
      if (k('sheet-camera').evaluate().isNotEmpty) {
        await t.binding.handlePopRoute();
        await h.go(t);
      }
      expect(h.box(t), 'Keep me');
      await h.close(t);
    },
  );

  testWidgets(
    'point 7: a camera closed without a photo sends nothing and keeps the text',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await h.type(t, 'Keep me');
      await h.clip(t, 'attach-photo');
      await h.tap(t, 'sheet-camera');
      expect(find.text('The camera could not take a photo.'), findsNothing);
      expect(h.fileMessages, isEmpty);
      await h.go(t, 100);
      if (k('sheet-camera').evaluate().isNotEmpty) {
        await t.binding.handlePopRoute();
        await h.go(t);
      }
      expect(h.box(t), 'Keep me');
      await h.close(t);
    },
  );

  testWidgets(
    'a photo copy that cannot be written: nothing sent, the text stays',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await h.type(t, 'Keep me');
      await h.clip(t, 'attach-photo');
      await tick(t, ['p0']);
      h.root.deleteSync(recursive: true);
      final blocker = File(h.root.path)..writeAsStringSync('x');
      addTearDown(() {
        if (blocker.existsSync()) blocker.deleteSync();
      });
      await h.tap(t, 'sheet-send');
      final error = t.takeException();
      expect(h.fileMessages, isEmpty);
      expect(h.box(t), 'Keep me');
      expect(find.text('Some photos could not be opened.'), findsOneWidget);
      expect(error, isNull);
      await h.close(t);
    },
  );
}

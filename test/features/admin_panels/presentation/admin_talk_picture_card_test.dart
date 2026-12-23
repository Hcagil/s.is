import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';

import '../../../support/attach_flow.dart' show tick;
import '../../../support/crop_fakes.dart' show png;
import '../../../support/talk_picker_host.dart';

const notSent = 'Not sent. Tap to try again.';
final card = find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> && key.value.startsWith('admin-file-bubble-');
});
final picture = find.descendant(of: card, matching: find.byType(Image));
final fileRow = find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> && key.value.startsWith('file-');
});

Future<void> sendPhoto(
  WidgetTester t,
  TalkPickerHost host, {
  int w = 40,
  int h = 40,
}) async {
  final bytes = (await t.runAsync(() => png(w, h)))!;
  host.gallery.loadResults['p0'] = PickedImage(
    bytes: bytes,
    contentType: 'image/png',
    extension: 'png',
    preview: bytes,
  );
  await host.type(t, 'Sea');
  await host.clip(t, 'attach-photo');
  await tick(t, ['p0']);
  await host.tap(t, 'sheet-send');
}

/// Closes the app without deleting anything and opens it again on the same phone.
Future<TalkPickerHost> restart(WidgetTester t, TalkPickerHost host) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
  host.container.dispose();
  final again = TalkPickerHost(root: host.root, store: host.store);
  await again.open(t);
  await again.go(t);
  return again;
}

void expectPicture() {
  expect(card, findsOneWidget);
  expect(picture, findsOneWidget);
  expect(fileRow, findsNothing);
  expect(find.descendant(of: card, matching: find.text('Sea')), findsOneWidget);
}

void main() {
  testWidgets('a photo is a picture while it is sending', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    h.transfer.hold = true;
    await sendPhoto(t, h);
    expectPicture();
    expect(h.fileMessages, isEmpty);
    h.transfer.finish(0);
    await h.go(t);
    await h.close(t);
  });

  testWidgets('a photo is a picture once sent', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    await sendPhoto(t, h);
    expect(h.fileMessages, hasLength(1));
    expectPicture();
    await h.close(t);
  });

  testWidgets('a sent photo is a picture after an app restart', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    await sendPhoto(t, h);
    final again = await restart(t, h);
    expectPicture();
    await again.close(t);
  });

  testWidgets(
    'a failed photo is a picture with its caption and the retry line; a tap sends it once',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      h.transfer.failNext = 1;
      await sendPhoto(t, h);
      expect(h.fileMessages, isEmpty);
      expectPicture();
      expect(find.text(notSent), findsOneWidget);
      await t.tap(find.text(notSent));
      await h.go(t);
      expect(h.fileMessages, hasLength(1));
      expect(h.fileMessages.single['caption'], 'Sea');
      expect(find.text(notSent), findsNothing);
      expectPicture();
      await h.close(t);
    },
  );

  testWidgets('a failed photo can be sent again after an app restart', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    h.transfer.failNext = 1;
    await sendPhoto(t, h);
    final again = await restart(t, h);
    expectPicture();
    expect(find.text(notSent), findsOneWidget);
    await t.tap(find.text(notSent));
    await again.go(t);
    expect(again.fileMessages, hasLength(1));
    expect(again.fileMessages.single['caption'], 'Sea');
    // Verify that the real photo bytes are sent after restart
    expect(
      again.transfer.asks.single.bytes,
      h.transfer.asks.single.bytes,
      reason: 'the photo itself goes out, not an empty file',
    );
    expect(find.text(notSent), findsNothing);
    await again.close(t);
  });

  for (final (name, w, h0) in [
    ('wide', 80, 40),
    ('tall', 40, 80),
    ('square', 40, 40),
  ]) {
    testWidgets('a $name photo keeps its shape', (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      await sendPhoto(t, h, w: w, h: h0);
      final size = t.getSize(picture);
      expect(size.width / size.height, closeTo(w / h0, 0.05));
      await h.close(t);
    });
  }

  testWidgets('a PDF stays a file row', (WidgetTester t) async {
    final h = TalkPickerHost();
    await h.open(t);
    final f = File('${h.root.path}/Plan.pdf')..writeAsStringSync('%PDF');
    h.files.pickResult = FilePick(
      files: [
        PickedFile(
          id: 'n1',
          path: f.path,
          name: 'Plan.pdf',
          mime: 'application/pdf',
          size: 4,
        ),
      ],
    );
    await h.clip(t, 'attach-file');
    expect(h.fileMessages, hasLength(1));
    expect(fileRow, findsWidgets);
    expect(picture, findsNothing);
    await h.close(t);
  });

  testWidgets('a photo chosen through File shows as a picture', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    final bytes = (await t.runAsync(() => png(40, 40)))!;
    final f = File('${h.root.path}/shot.png')..writeAsBytesSync(bytes);
    h.files.pickResult = FilePick(
      files: [
        PickedFile(
          id: 'n1',
          path: f.path,
          name: 'shot.png',
          mime: 'image/png',
          size: bytes.length,
        ),
      ],
    );
    await h.clip(t, 'attach-file');
    expect(h.fileMessages, hasLength(1));
    expect(picture, findsOneWidget);
    expect(fileRow, findsNothing);
    await h.close(t);
  });

  testWidgets('a photo whose file is gone from the phone does not crash', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    await sendPhoto(t, h);
    for (final f in h.root.listSync(recursive: true).whereType<File>()) {
      f.deleteSync();
    }
    final again = await restart(t, h);
    expect(t.takeException(), isNull);
    expect(card, findsOneWidget);
    await again.go(t, 40);
    expect(picture, findsNothing, reason: 'no picture without its file');
    expect(
      find.descendant(of: card, matching: fileRow),
      findsWidgets,
      reason: 'the file card instead',
    );
    await again.close(t);
  });
}

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_talk_computer_photo_test.dart' as computer;
import '../../../support/talk_picker_host.dart';
import 'admin_talk_picture_card_test.dart' as own;

import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/core/failure.dart';

/// A minimal CRC‑32 implementation (polynomial 0xEDB88320).
int crc32(Uint8List data) {
  var crc = 0xffffffff;
  for (var byte in data) {
    var c = byte ^ (crc & 0xff);
    for (var i = 0; i < 8; i++) {
      if ((c & 1) != 0) {
        c = (c >> 1) ^ 0xedb88320;
      } else {
        c = c >> 1;
      }
    }
    crc = (crc >> 8) ^ c;
  }
  return crc ^ 0xffffffff;
}

/// Builds a real 1‑bit‑per‑pixel gray PNG with the given dimensions.
Uint8List grayPng(int w, int h) {
  final signature = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);

  // IHDR chunk
  final ihdrData = Uint8List(13)
    ..buffer.asByteData().setUint32(0, w, Endian.big)
    ..buffer.asByteData().setUint32(4, h, Endian.big)
    ..setRange(8, 13, [
      1,
      0,
      0,
      0,
      0,
    ]); // bit depth 1, color 0, compression 0, filter 0, interlace 0
  final ihdr = _chunk('IHDR', ihdrData);

  // IDAT chunk
  final rowBytes = (w + 7) ~/ 8;
  final raw = Uint8List(h * (1 + rowBytes));
  // all zeros, so no need to fill
  final idatData = Uint8List.fromList(ZLibCodec().encode(raw));
  final idat = _chunk('IDAT', idatData);

  // IEND chunk
  final iend = _chunk('IEND', Uint8List(0));

  return Uint8List.fromList([...signature, ...ihdr, ...idat, ...iend]);
}

Uint8List _chunk(String type, Uint8List data) {
  final typeBytes = Uint8List.fromList(type.codeUnits);
  final length = Uint8List(4)
    ..buffer.asByteData().setUint32(0, data.length, Endian.big);
  final crcData = Uint8List.fromList([...typeBytes, ...data]);
  final crc = Uint8List(4)
    ..buffer.asByteData().setUint32(0, crc32(crcData), Endian.big);
  return Uint8List.fromList([...length, ...typeBytes, ...data, ...crc]);
}

void main() {
  const limitW = 8000;
  const limitH = 5000;
  const overW = 1005;
  const overH = 39801; // 40,000,005 pixels, smallest above limit

  testWidgets('a computer photo of 40,000,000 pixels is a picture', (
    WidgetTester t,
  ) async {
    final h = TalkPickerHost();
    await h.open(t);
    final f = File('${h.root.path}/in.png')
      ..writeAsBytesSync(grayPng(limitW, limitH));
    h.transfer.receiveResult = Ok(f.path);
    await computer.arrive(t, h, computer.photoItem(w: limitW, h: limitH));
    await h.go(t, 40);
    expect(computer.picture, findsOneWidget);
    expect(computer.fileRow, findsNothing);
    await h.close(t);
  });

  testWidgets(
    'a computer photo above 40,000,000 pixels is a file row; a tap does not open it big',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      final f = File('${h.root.path}/in.png')
        ..writeAsBytesSync(grayPng(overW, overH));
      h.transfer.receiveResult = Ok(f.path);
      await computer.arrive(t, h, computer.photoItem(w: overW, h: overH));
      await h.go(t, 40);
      expect(computer.picture, findsNothing);
      expect(computer.fileRow, findsOneWidget);
      await t.tap(computer.fileRow);
      await h.go(t, 40);
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets(
    'an own picture of 40,000,000 pixels chosen through File is a picture',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      final bytes = grayPng(limitW, limitH);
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
      await h.go(t, 40);
      expect(h.fileMessages, hasLength(1));
      expect(own.picture, findsOneWidget);
      expect(own.fileRow, findsNothing);
      await h.close(t);
    },
  );

  testWidgets(
    'an own picture above 40,000,000 pixels chosen through File is a file row',
    (WidgetTester t) async {
      final h = TalkPickerHost();
      await h.open(t);
      final bytes = grayPng(overW, overH);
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
      await h.go(t, 40);
      expect(h.fileMessages, hasLength(1));
      expect(own.picture, findsNothing);
      expect(own.fileRow, findsWidgets);
      expect(t.takeException(), isNull);
      await h.close(t);
    },
  );

  testWidgets('the test pictures are real pictures', (WidgetTester t) async {
    await t.runAsync(() async {
      final w = limitW;
      final h = limitH;
      final buffer = await ui.ImmutableBuffer.fromUint8List(grayPng(w, h));
      final d = await ui.ImageDescriptor.encoded(buffer);
      expect((d.width, d.height), equals((w, h)));
    });
    await t.runAsync(() async {
      final w = overW;
      final h = overH;
      final buffer = await ui.ImmutableBuffer.fromUint8List(grayPng(w, h));
      final d = await ui.ImageDescriptor.encoded(buffer);
      expect((d.width, d.height), equals((w, h)));
    });
  });
}

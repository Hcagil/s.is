import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';

import 'crop_fakes.dart' show png;
import 'talk_place_rig.dart';

extension TalkPlaceMore on TalkPlaceRig {
  /// A photo chosen through File: the phone notes no width and height for it.
  Future<String> sendPhotoFile(WidgetTester t, int w, int hgt) async {
    final bytes = (await t.runAsync(() => png(w, hgt)))!;
    final name = 'shot${h.fileMessages.length}.png';
    final file = File('${h.root.path}/$name')..writeAsBytesSync(bytes);
    h.files.pickResult = FilePick(
      files: [
        PickedFile(
          id: name,
          path: file.path,
          name: name,
          mime: 'image/png',
          size: bytes.length,
        ),
      ],
    );
    await h.clip(t, 'attach-file');
    await h.go(t, 20);
    return 'admin-file-bubble-u${h.fileMessages.last['fileId']}';
  }

  /// The phone's clock.
  void clock(int seconds) =>
      h.now = DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);

  /// Leaves the conversation and opens it again.
  Future<void> reopen(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await h.go(t);
    await h.tap(
      t,
      place == overMock ? 'admin-preview-chat' : 'admin-conv-tile-c1',
    );
    await h.go(t);
  }
}

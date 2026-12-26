import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../../support/fakes.dart' show photoPng;
import '../../../support/talk_picker_host.dart';

/// The photo that will be used for the picker.
final photo = PickedImage(
  bytes: photoPng,
  contentType: 'image/png',
  extension: 'png',
  preview: photoPng,
);

/// Helper that finishes sending a photo from the big view.
Future<void> finish(WidgetTester t, TalkPickerHost h) async {
  await h.go(t, 40);
  final send = find.byKey(const ValueKey('preview-send'));
  if (send.evaluate().isNotEmpty) {
    await t.tap(send);
    await h.go(t, 40);
  }
}

void main() {
  // PART A – clock movement while picker is open

  for (final (d, locks) in [
    (Duration.zero, false),
    (const Duration(milliseconds: -1), true),
    (const Duration(hours: -1), true),
    (const Duration(minutes: 1, seconds: 59, milliseconds: 999), false),
    (const Duration(minutes: 2), true),
  ]) {
    testWidgets(
      'the clock moved by ${d.inMilliseconds} ms with the photo grid open: ${locks ? 'locked' : 'not locked'}',
      (WidgetTester t) async {
        final h = TalkPickerHost();
        await h.open(t);
        await h.clip(t, 'attach-photo');
        final grid = find.byKey(const ValueKey('sheet-photo-p0'));
        expect(grid, findsOneWidget, reason: 'setup');
        h.unlock.result = AdminUnlockResult.cancelled;
        await h.away(t, d, asleep: true);
        await h.back(t);
        expect(h.unlocked, !locks);
        expect(h.unlock.calls, locks ? 2 : 1);
        expect(grid, locks ? findsNothing : findsOneWidget);
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }

  // PART B – photo from camera after clock movement

  for (final (d, dropped) in [
    (const Duration(minutes: -5), true),
    (const Duration(seconds: 30), false),
  ]) {
    testWidgets(
      'a photo from the camera after the clock moved by ${d.inSeconds} s: ${dropped ? 'dropped' : 'sent once'}',
      (WidgetTester t) async {
        final h = TalkPickerHost();
        h.picker.shot = photo;
        await h.open(t);
        await h.type(t, 'Look here');
        await h.clip(t, 'attach-photo');
        h.picker.hold();
        await h.tap(t, 'sheet-camera');
        expect(h.picker.cameraCalls, 1, reason: 'setup: it is open');
        if (dropped) h.unlock.result = AdminUnlockResult.cancelled;
        await h.away(t, d, asleep: true);
        await h.back(t);
        h.picker.release();
        await finish(t, h);
        expect(h.unlocked, !dropped);
        expect(h.unlock.calls, dropped ? 2 : 1);
        expect(h.transfer.asks, dropped ? isEmpty : hasLength(1));
        expect(h.fileMessages, dropped ? isEmpty : hasLength(1));
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }
}

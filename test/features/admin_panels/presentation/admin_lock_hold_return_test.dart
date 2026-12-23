import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import '../../../support/fakes.dart' show photoPng;
import '../../../support/talk_picker_host.dart';

final photo = PickedImage(
  bytes: photoPng,
  contentType: 'image/png',
  extension: 'png',
  preview: photoPng,
);

/// The camera or the phone's Gallery is open over the photo grid; its photo comes back with h.picker.release().
Future<TalkPickerHost> waiting(WidgetTester t, String tile) async {
  final h = TalkPickerHost();
  h.picker.shot = photo;
  h.picker.offered = [photo];
  await h.open(t);
  await h.type(t, 'Look here');
  await h.clip(t, 'attach-photo');
  h.picker.hold();
  await h.tap(t, tile);
  expect(
    h.picker.cameraCalls + h.picker.attachmentCalls,
    1,
    reason: 'setup: it is open',
  );
  return h;
}

/// Sends from the big view when the photo opened there.
Future<void> finish(WidgetTester t, TalkPickerHost h) async {
  await h.go(t, 40);
  final send = find.byKey(const ValueKey('preview-send'));
  if (send.evaluate().isNotEmpty) {
    await t.tap(send);
    await h.go(t, 40);
  }
}

void main() {
  const tests = [
    {'name': 'camera', 'tile': 'sheet-camera'},
    {'name': 'Gallery', 'tile': 'sheet-from-app'},
  ];

  for (final test in tests) {
    final name = test['name'] as String;
    final tile = test['tile'] as String;

    testWidgets(
      '$name: a photo that comes back after the app is in front is sent once',
      (WidgetTester t) async {
        final h = await waiting(t, tile);
        await h.away(t, const Duration(seconds: 30));
        await h.back(t);
        h.picker.release();
        await finish(t, h);
        expect(h.fileMessages, hasLength(1));
        expect(h.fileMessages.single['caption'], 'Look here');
        await h.close(t);
      },
    );

    testWidgets(
      '$name: a photo that comes back while the app still counts as in the background is sent once',
      (WidgetTester t) async {
        final h = await waiting(t, tile);
        await h.away(t, const Duration(seconds: 30));
        h.picker.release();
        await h.go(t);
        await h.back(t);
        await finish(t, h);
        expect(h.fileMessages, hasLength(1));
        expect(h.fileMessages.single['caption'], 'Look here');
        await h.close(t);
      },
    );

    testWidgets('$name: a photo that comes back after a real lock is dropped', (
      WidgetTester t,
    ) async {
      final h = await waiting(t, tile);
      h.unlock.result = AdminUnlockResult.cancelled;
      await h.away(t, const Duration(minutes: 2, seconds: 5));
      expect(h.unlocked, isFalse, reason: 'setup: locked');
      await h.back(t);
      h.picker.release();
      await finish(t, h);
      expect(h.transfer.asks, isEmpty);
      expect(h.fileMessages, isEmpty);
      expect(find.text('Look here'), findsNothing);
      expect(t.takeException(), isNull);
      await h.close(t);
    });
  }

  const sleepTests = [
    {'duration': Duration(minutes: 1, seconds: 59), 'locked': false},
    {'duration': Duration(minutes: 2), 'locked': true},
    {'duration': Duration(minutes: 30), 'locked': true},
  ];

  for (final st in sleepTests) {
    final d = st['duration'] as Duration;
    final locks = st['locked'] as bool;
    testWidgets(
      'the phone slept ${d.inSeconds} s with the photo grid open: ${locks ? 'locked' : 'still open'} on the way back',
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
        await h.close(t);
      },
    );
  }
}

// A file chosen in the phone's own file screen goes out once, even after a lock;
// photos and videos are dropped.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/talk_picker_host.dart';

void main() {
  for (final (d, locks) in [
    (const Duration(hours: -1), true),
    (const Duration(minutes: 2), true),
    (const Duration(seconds: 30), false),
  ]) {
    testWidgets(
      'a file from the chooser after the clock moved by ${d.inSeconds} s (${locks ? 'locked' : 'not locked'}): sent once',
      (WidgetTester t) async {
        final p = OwnFolderPhone();
        final h = TalkPickerHost(root: p.files, extra: p.extra);
        await h.open(t);
        p.chooser.gate = Completer<void>();
        await h.type(t, 'Look here');
        await h.clip(t, 'attach-file');
        await h.go(t);
        if (locks) h.unlock.result = AdminUnlockResult.cancelled;
        await h.away(t, d, asleep: true);
        await h.back(t);
        expect(h.unlocked, !locks, reason: 'setup');
        expect(h.unlock.calls, locks ? 2 : 1, reason: 'setup');
        if (locks) nothingReadable(h);
        p.chooser.gate!.complete();
        await h.go(t, 60);
        expect(h.transfer.asks, hasLength(1));
        expect(
          h.transfer.asks.single.bytes,
          isNotNull,
          reason: 'the file itself goes out',
        );
        expect(h.fileMessages, hasLength(1));
        expect(h.fileMessages.single['conv'], 'c1');
        if (locks) nothingReadable(h);
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }
}

void nothingReadable(TalkPickerHost h) {
  expect(h.unlocked, isFalse);
  expect(find.text('Look here'), findsNothing);
  expect(find.text('Topic'), findsNothing);
  expect(find.byKey(const ValueKey('admin-talk-input')), findsNothing);
}

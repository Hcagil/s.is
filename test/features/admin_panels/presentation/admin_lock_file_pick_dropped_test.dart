// test/features/admin_panels/presentation/admin_lock_file_pick_dropped_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/talk_picker_host.dart';

void main() {
  for (final (d, dropped) in [
    (const Duration(hours: -1), true),
    (const Duration(minutes: 2), true),
    (const Duration(seconds: 30), false),
  ]) {
    testWidgets(
      'a file from the chooser after the clock moved by ${d.inSeconds} s: ${dropped ? 'dropped' : 'sent once'}',
      (WidgetTester t) async {
        final p = OwnFolderPhone();
        final h = TalkPickerHost(root: p.files, extra: p.extra);
        await h.open(t);
        p.chooser.gate = Completer<void>();
        await h.clip(t, 'attach-file');
        await h.go(t);
        if (dropped) h.unlock.result = AdminUnlockResult.cancelled;
        await h.away(t, d, asleep: true);
        await h.back(t);
        expect(h.unlocked, !dropped, reason: 'setup');
        expect(h.unlock.calls, dropped ? 2 : 1, reason: 'setup');
        p.chooser.gate!.complete();
        await h.go(t, 60);
        expect(h.transfer.asks, dropped ? isEmpty : hasLength(1));
        expect(h.fileMessages, dropped ? isEmpty : hasLength(1));
        expect(h.entries, dropped ? isEmpty : hasLength(1));
        if (dropped) {
          expect(
            p.copies,
            isEmpty,
            reason: 'no copy of a dropped file is left',
          );
        }
        expect(t.takeException(), isNull);
        await h.close(t);
      },
    );
  }
}

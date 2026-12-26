import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../support/mock_in_chat.dart' show loadAppFont;
import '../../../support/talk_place_more.dart';
import '../../../support/talk_place_rig.dart';
import '../../../support/mock_list_host.dart';
import 'admin_talk_photo_drag_test.dart' show chat, readUpAndDown;

/// Reads the stored photo entries from the phone's secure storage.
Future<List<Map<String, dynamic>>> storedPhotos(WidgetTester t) async {
  final raw = await t.runAsync(
    () => const FlutterSecureStorage().read(key: 'sis.admin.files'),
  );
  final doc = jsonDecode(raw!) as Map<String, dynamic>;
  return (doc['e'] as List)
      .cast<Map<String, dynamic>>()
      .where((e) => e['dir'] == 'up')
      .toList();
}

/// Removes width and height from all stored photo entries.
Future<void> forgetSizes(WidgetTester t) async {
  await t.runAsync(() async {
    const s = FlutterSecureStorage();
    final raw = await s.read(key: 'sis.admin.files');
    final doc = jsonDecode(raw!) as Map<String, dynamic>;
    for (final e in (doc['e'] as List).cast<Map<String, dynamic>>()) {
      if (e['dir'] == 'up') {
        (e['meta'] as Map?)
          ?..remove('w')
          ..remove('h');
      }
    }
    await s.write(key: 'sis.admin.files', value: jsonEncode(doc));
  });
}

/// Restarts the rig with a mock host that uses the same store and root.
TalkPlaceRig restart(TalkPlaceRig old) => TalkPlaceRig(
  old.place,
  host: MockListHost(
    store: old.h.store,
    root: old.h.root,
    photoIds: const ['p0'],
  ),
);

void main() {
  setUpAll(loadAppFont);

  for (final place in [overMock, inTalk]) {
    testWidgets(
      '$place: photos sent before the update get their size, kept over a restart, and the second opening does not jump',
      (WidgetTester t) async {
        // 1. First run: send three photos.
        final first = TalkPlaceRig(place);
        final keys = await chat(
          t,
          first,
          (n) => first.sendPhotoFile(t, 540, 1200 + n),
        );
        await first.h.close(t);

        // 2. Forget sizes in storage.
        await forgetSizes(t);
        final before = await storedPhotos(t);
        expect(
          before.map((e) => (e['meta'] as Map?)?['w']),
          everyElement(isNull),
          reason: 'setup: old stored rows',
        );

        // 3. Restart and open conversation again.
        final second = restart(first);
        await second.open(t, List.of(first.sent));
        await second.h.go(t, 40);
        await second.h.close(t);

        // 4. Check that sizes were recorded.
        final kept = await storedPhotos(t);
        expect(kept.length, 3);
        expect(kept.map((e) => (e['meta'] as Map?)?['w']), [
          540,
          540,
          540,
        ], reason: 'width noted and saved');
        expect(
          kept.map((e) => (e['meta'] as Map?)?['h']),
          unorderedEquals([1200, 1201, 1202]),
          reason: 'height noted and saved',
        );

        // 5. Restart again and verify no jumps.
        final third = restart(second);
        await third.open(t, List.of(first.sent));
        final log = await readUpAndDown(t, third, keys.first);
        await third.h.close(t);
        expect(log.jumps, isEmpty, reason: log.report);
      },
    );
  }
}

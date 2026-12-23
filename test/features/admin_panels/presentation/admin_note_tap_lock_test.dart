// test/features/admin_panels/presentation/admin_note_tap_lock_test.dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';

import '../../../support/crop_fakes.dart' show png;
import '../application/admin_fakes.dart';
import '../application/admin_file_fakes.dart';
import 'admin_note_tap_test.dart' show pumpApp;

import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/presentation/admin_panels_screen.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/fakes.dart';

AdminItem dash = AdminItem(
  id: 'dashboard',
  kind: 'dashboard',
  seq: 1,
  removed: false,
  fields: {
    'working': [],
    'sessions': [],
    'bridge_uid': '11111111-2222-4333-8444-555555555555',
  },
);

AdminItem conv = AdminItem(
  id: 'c:c-1',
  kind: 'talk',
  seq: 1,
  removed: false,
  fields: {
    'id': 'c-1',
    'topic': 'Topic c-1',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
  },
);

AdminItem photo = AdminItem(
  id: 'f1',
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(name: 'shot.png', mime: 'image/png', conv: 'c-1').toJson(),
    'kind': 'file',
    'v': 1,
    'media': 'image',
    'w': 80,
    'h': 40,
  },
);

Future<void> go(WidgetTester t, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 4)),
    );
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  for (final taps in [1, 2]) {
    testWidgets(
      'panels opened by $taps notification tap(s), then the app goes away: the big photo is gone',
      (t) async {
        final root = Directory.systemTemp.createTempSync('note_lock');
        addTearDown(() => root.deleteSync(recursive: true));
        final bytes = (await t.runAsync(() => png(80, 40)))!;
        final f = File('${root.path}/in.png')..writeAsBytesSync(bytes);
        final transfer = FakeAdminFileTransfer()..receiveResult = Ok(f.path);
        final repo = FakeAdminRepository();
        repo.fetchQueue = [
          [
            snapRow(1, 1, cursor: 5, items: [dash, conv], files: [photo]),
          ],
        ];
        final push = PushSourceFake();
        final unlock = FakeAdminUnlock();
        await pumpApp(
          t,
          repo,
          push,
          unlock,
          extra: [
            adminFileTransferProvider.overrideWithValue(transfer),
            adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
            adminClockProvider.overrideWithValue(
              () => DateTime.fromMillisecondsSinceEpoch(
                testNowSeconds * 1000,
                isUtc: true,
              ),
            ),
          ],
        );
        for (var i = 0; i < taps; i++) {
          push.openConversation('admin:c-1');
          await go(t, 40);
        }
        expect(
          find.byType(AdminPanelsScreen),
          findsOneWidget,
          reason: 'setup: the panels are open',
        );
        final picture = find.descendant(
          of: find.byKey(const ValueKey('admin-file-bubble-f1')),
          matching: find.byKey(const ValueKey('attachment-image')),
        );
        await t.tap(picture);
        await go(t, 40);
        expect(
          find.byType(InteractiveViewer),
          findsWidgets,
          reason: 'setup: the photo is open big',
        );
        unlock.result = AdminUnlockResult.cancelled;
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          t.binding.handleAppLifecycleStateChanged(s);
        }
        await t.pump(const Duration(minutes: 2, seconds: 5));
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          t.binding.handleAppLifecycleStateChanged(s);
        }
        await go(t, 40);
        expect(
          find.byType(InteractiveViewer),
          findsNothing,
          reason: 'the photo is not readable',
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      },
    );
  }
}

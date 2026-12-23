import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/disk_videos_fake.dart';
import '../../../support/l10n.dart';
import '../../../support/mock_list_host.dart';
import '../application/admin_fakes.dart';

const about = {'mock': 5, 'name': 'Tag back', 'version': 3};
final notSent = find.text('Not sent. Tap to try again.');

/// The chat opened inside mock 5 "Tag back" v3.
Future<void> openChat(WidgetTester t, MockListHost h) async {
  await h.openPanels(t);
  await h.addMocks(t, [mockItem('f1', 5, version: 3)]);
  await h.openTab(t, 'Mock');
  await h.openMockChat(t, 'f1');
}

/// The same conversation from the Talk tab, where there is no chip.
Future<void> openTalk(WidgetTester t, MockListHost h) async {
  await h.openTab(t, 'Talk');
  await h.tap(t, 'admin-conv-tile-c1');
  expect(aboutChip, findsNothing, reason: 'setup: no chip here');
}

/// Closes the chat of the mock and the mock.
Future<void> leaveMock(WidgetTester t, MockListHost h) async {
  await t.tapAt(const Offset(10, 10));
  await h.go(t);
  await t.tap(find.text(l10nEn.adminPreviewClose));
  await h.go(t);
}

Future<void> sendPlan(WidgetTester t, MockListHost h) async {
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
}

/// Everything the phone keeps in its secure storage, as text.
Future<String> kept() async =>
    (await const FlutterSecureStorage().readAll()).toString();

String snapshot(MockListHost h) =>
    (h.container.read(adminSnapshotStoreProvider) as FakeAdminSnapshotStore)
        .saved
        ?.snapshot
        .toJson()
        .toString() ??
    '';

void main() {
  // Test A
  testWidgets('a failed upload sent again from the Talk tab keeps the mock', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    h.transfer.failNext = 1;
    await sendPlan(t, h);
    expect(notSent, findsOneWidget, reason: 'setup: the upload failed');
    expect(h.fileMessages, isEmpty, reason: 'setup');
    await leaveMock(t, h);
    await openTalk(t, h);
    await t.tap(notSent);
    await h.go(t);
    expect(h.fileMessages.single['about'], about);
    await h.close(t);
  });

  // Test B
  testWidgets('a failed message of a file sent again keeps the mock', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    h.repo.sendResult = const Err(NetworkFailure('x'));
    await sendPlan(t, h);
    expect(notSent, findsOneWidget, reason: 'setup');
    h.repo.sendResult = null;
    await leaveMock(t, h);
    await openTalk(t, h);
    await t.tap(notSent);
    await h.go(t);
    expect(h.fileMessages.last['about'], about);
    await h.close(t);
  });

  // Test C
  testWidgets('sent again after an app restart: the mock is still there', (
    t,
  ) async {
    final h = MockListHost();
    await openChat(t, h);
    h.transfer.failNext = 1;
    await sendPlan(t, h);
    expect(notSent, findsOneWidget);
    await h.close(t);
    final again = MockListHost(store: h.store, root: h.root);
    await again.openPanels(t);
    await openTalk(t, again);
    expect(notSent, findsOneWidget, reason: 'setup: the row is back');
    await t.tap(notSent);
    await again.go(t);
    expect(again.fileMessages.single['about'], about);
    await again.close(t);
  });

  // Test D
  testWidgets('a video that failed to shrink, sent again: keeps the mock', (
    t,
  ) async {
    final root = Directory.systemTemp.createTempSync('mock_video');
    final v = DiskVideosFake(root.path);
    v.pickResult = VideoPick(videos: [v.source('a')]);
    final h = MockListHost(root: root, videos: v);
    await openChat(t, h);
    await h.clip(t, 'attach-video');
    await h.tap(t, 'video-send');
    v.compressFail(0, const VideoFailedFailure());
    await h.go(t);
    expect(notSent, findsOneWidget, reason: 'setup');
    await leaveMock(t, h);
    await openTalk(t, h);
    await t.tap(notSent);
    await h.go(t);
    v.compressOk(1);
    await h.go(t);
    expect(h.fileMessages.single['about'], about);
    await h.close(t);
  });

  // Test E
  testWidgets(
    'point 8: a stored row without a mock opens and is sent without one',
    (t) async {
      final h = MockListHost();
      await h.openPanels(t);
      await openTalk(t, h);
      h.transfer.failNext = 1;
      await sendPlan(t, h);
      expect(
        await t.runAsync(kept),
        isNot(contains('about')),
        reason: 'setup: the old form',
      );
      expect(await t.runAsync(kept), contains('Plan.pdf'), reason: 'setup');
      await h.close(t);
      final again = MockListHost(store: h.store, root: h.root);
      await again.openPanels(t);
      await openTalk(t, again);
      expect(notSent, findsOneWidget);
      await t.tap(notSent);
      await again.go(t);
      expect(again.fileMessages.single.containsKey('about'), isFalse);
      expect(find.textContaining('About '), findsNothing);
      await again.close(t);
    },
  );

  // Test F
  for (final name in ['not the owner any more', 'signed out']) {
    testWidgets('$name: no store keeps a mock name of a message', (t) async {
      final h = MockListHost();
      await openChat(t, h);
      await sendPlan(t, h);
      await h.computer(
        t,
        (seq) => [
          AdminItem(
            id: 'm:m1',
            kind: 'talk',
            seq: seq,
            removed: false,
            fields: {
              'id': 'm1',
              'at': 1000,
              'from': 'owner',
              'text': 'with a mock',
              'conv': 'c1',
              'about': about,
            },
          ),
        ],
      );
      await h.type(t, 'half typed');
      await t.pump(const Duration(seconds: 3));
      await h.go(t);
      expect(
        await t.runAsync(kept),
        contains('about'),
        reason: 'setup: stored with the file',
      );
      expect(
        snapshot(h),
        contains('about'),
        reason: 'setup: stored with the message',
      );
      if (name == 'signed out') {
        h.emit(const SignedOut());
      } else {
        h.repo.statusResult = const Ok<AdminStatus?>(null);
        await t.runAsync(
          () => h.container.read(adminPanelsProvider.notifier).refresh(),
        );
      }
      await h.go(t, 60);
      final left = '${await t.runAsync(kept)} ${snapshot(h)} ${h.drafts.saved}';
      expect(left, isNot(contains('about')));
      expect(left, isNot(contains('Tag back')));
      expect(h.entries, isEmpty);
      await h.close(t);
    });
  }

  // Test G
  testWidgets('a draft never holds the mock', (t) async {
    final h = MockListHost();
    await openChat(t, h);
    await h.type(t, 'half typed');
    await t.pump(const Duration(seconds: 3));
    await h.go(t);
    expect(h.drafts.saved.toString(), contains('half typed'), reason: 'setup');
    expect(h.drafts.saved.toString(), isNot(contains('Tag back')));
    await h.close(t);
  });
}

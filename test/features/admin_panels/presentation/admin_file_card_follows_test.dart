import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/admin_file.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_file_rules.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';

import '../application/admin_file_fakes.dart';

import 'package:sis/features/admin_panels/data/secure_admin_file_store.dart';
import 'package:sis/core/failure.dart';

import '../../../support/admin_own_photo_rig.dart';

import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

final convB = AdminItem(
  id: 'c:c-2',
  kind: 'talk',
  seq: 1,
  removed: false,
  fields: {
    'id': 'c-2',
    'topic': 'Other',
    'at': 1000,
    'unread': false,
    'waiting': 0,
    'conv': true,
    'hist_at': 1,
  },
);

AdminItem withConv(AdminItem line, String? conv) {
  final copy = AdminItem(
    id: line.id,
    kind: line.kind,
    seq: line.seq,
    removed: line.removed,
    fields: Map<String, Object?>.from(line.fields),
  );
  if (conv == null) {
    copy.fields.remove('conv');
  } else {
    copy.fields['conv'] = conv;
  }
  return copy;
}

final bare = find.textContaining("[file from the owner's phone]");

String realPicture() {
  final dir = Directory.systemTemp.createTempSync('card');
  addTearDown(() => dir.deleteSync(recursive: true));
  final bytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  );
  File('${dir.path}/name.jpg').writeAsBytesSync(bytes);
  return '${dir.path}/name.jpg';
}

Future<void> openConv(OwnPhotoRig rig, String id) async {
  await rig.tester.tap(find.byKey(const ValueKey('admin-talk-back')));
  await rig.frames();
  await rig.tester.tap(find.byKey(ValueKey('admin-conv-tile-$id')));
  await rig.frames();
}

Future<String> sendInA(OwnPhotoRig rig) async {
  rig.transfer.keepSentResult = Ok(realPicture());
  rig.start(AdminRail.cloud);
  rig.full(AdminRail.cloud, [convB]);
  await rig.openConversation();
  await rig.sendPhoto();
  final id = rig.sentId(AdminRail.cloud, 0);
  rig.delta(AdminRail.cloud, [ownLine('m-1', fileId: id)]);
  await rig.poll();
  rig.expectHolds('m-1');
  expect(
    photoCards,
    findsOneWidget,
    reason: 'setup: the card is in the old conversation',
  );
  return id;
}

void main() {
  void scene(String name, Future<void> Function(OwnPhotoRig rig) body) {
    testWidgets(name, (tester) async {
      final rig = OwnPhotoRig(tester);
      await body(rig);
      await rig.stop();
    });
  }

  scene(
    'a card follows its message to the other conversation, and nothing is sent, fetched or deleted',
    (rig) async {
      final id = await sendInA(rig);
      final path = (rig.transfer.keepSentResult as Ok<String>).value;
      final deletedObjects = rig.transfer.deletedObjects.length;
      final deletedFiles = rig.transfer.deletedFiles.length;

      rig.delta(AdminRail.cloud, [
        withConv(ownLine('m-1', fileId: id, seq: 3), 'c-2'),
      ]);
      await rig.poll();

      expect(
        photoCards,
        findsNothing,
        reason: 'gone from the old conversation',
      );
      expect(bare, findsNothing);

      await openConv(rig, 'c-2');
      expect(photoCards, findsOneWidget);
      expect(photoLine('m-1'), findsNothing);
      expect(bare, findsNothing);

      expect(rig.transfer.uploads, hasLength(1));
      expect(rig.transfer.receives, isEmpty);
      expect(rig.transfer.deletedObjects, hasLength(deletedObjects));
      expect(rig.transfer.deletedFiles, hasLength(deletedFiles));

      final loading = SecureAdminFileStore().load();
      await rig.frames();
      final saved = await loading;
      expect(saved.single.conv, 'c-2');
      expect(saved.single.localPath, path);

      Future<void> load() async {
        for (var i = 0; i < 6; i++) {
          await rig.tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await rig.frames();
        }
      }

      await load();
      await rig.tester.tap(photoCards);
      await load();
      expect(
        find.byType(InteractiveViewer),
        findsWidgets,
        reason: 'the picture opens',
      );
    },
  );

  scene(
    'after an app restart the card is in the new conversation and not in the old one',
    (rig) async {
      final id = await sendInA(rig);
      rig.delta(AdminRail.cloud, [
        withConv(ownLine('m-1', fileId: id, seq: 3), 'c-2'),
      ]);
      await rig.poll();
      await rig.stop();
      final loading = SecureAdminFileStore().load();
      await rig.frames();
      expect((await loading).single.conv, 'c-2', reason: 'saved on the phone');
      rig.start(AdminRail.cloud);
      rig.full(AdminRail.cloud, [convB]);
      await rig.openConversation();
      await rig.poll();
      expect(photoCards, findsNothing, reason: 'not in the old conversation');
      await openConv(rig, 'c-2');
      expect(photoCards, findsOneWidget);
      expect(bare, findsNothing);
    },
  );

  scene(
    'a photo still being sent keeps its place and follows after it is sent',
    (rig) async {
      rig.transfer.keepSentResult = Ok(realPicture());
      rig.start(AdminRail.cloud);
      rig.full(AdminRail.cloud, [convB]);
      await rig.openConversation();
      final hold = Completer<Result<AdminFilePointer>>();
      rig.transfer.uploadHold = hold;
      final sending = rig.container
          .read(adminFilesProvider.notifier)
          .send(
            path: '/p/name.jpg',
            name: 'name.jpg',
            mime: 'image/jpeg',
            size: 100,
            conv: 'c-1',
          );
      await rig.frames();
      final entry = rig.container.read(adminFilesProvider).single;
      expect(entry.state, AdminFileState.sending, reason: 'setup');
      final id = entry.id.substring(1);
      rig.delta(AdminRail.cloud, [withConv(ownLine('m-1', fileId: id), 'c-2')]);
      await rig.poll();
      rig.expectHolds('m-1');
      expect(
        rig.container.read(adminFilesProvider).single.conv,
        'c-1',
        reason: 'a row being sent keeps its place',
      );
      expect(photoCards, findsOneWidget);
      hold.complete(
        Ok(
          testPointer(
            dir: AdminFileDir.up,
            name: 'name.jpg',
            mime: 'image/jpeg',
            conv: 'c-1',
          ),
        ),
      );
      await rig.frames();
      await sending;
      rig.delta(AdminRail.cloud, [
        withConv(ownLine('m-1', fileId: id, seq: 3), 'c-2'),
      ]);
      await rig.poll();
      expect(rig.container.read(adminFilesProvider).single.conv, 'c-2');
      expect(
        photoCards,
        findsNothing,
        reason: 'gone from the old conversation',
      );
      await openConv(rig, 'c-2');
      expect(photoCards, findsOneWidget);
    },
  );

  scene('a line without a conversation changes nothing', (rig) async {
    final id = await sendInA(rig);
    rig.delta(AdminRail.cloud, [
      withConv(ownLine('m-1', fileId: id, seq: 3), null),
    ]);
    await rig.poll();
    expect(rig.container.read(adminFilesProvider).single.conv, 'c-1');
    expect(photoCards, findsOneWidget);
    await openConv(rig, 'c-2');
    expect(photoCards, findsNothing);
  });

  scene('a photo with a caption follows its message and keeps the caption', (
    rig,
  ) async {
    // local function: the line with 'caption': 'Sea' added to a copy of its fields
    AdminItem captioned(AdminItem line) => AdminItem(
      id: line.id,
      kind: line.kind,
      seq: line.seq,
      removed: line.removed,
      fields: {...line.fields, 'caption': 'Sea'},
    );

    final id = await sendInA(rig);
    rig.delta(AdminRail.cloud, [captioned(ownLine('m-1', fileId: id, seq: 3))]);
    await rig.poll();
    final sea = find.descendant(of: photoCards, matching: find.text('Sea'));
    expect(sea, findsOneWidget, reason: 'setup: the caption is on the card');
    rig.delta(AdminRail.cloud, [
      withConv(captioned(ownLine('m-1', fileId: id, seq: 4)), 'c-2'),
    ]);
    await rig.poll();
    expect(photoCards, findsNothing);
    expect(find.text('Sea'), findsNothing);
    await openConv(rig, 'c-2');
    expect(photoCards, findsOneWidget);
    expect(sea, findsOneWidget);
    expect(bare, findsNothing);
  });
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';

import '../../../support/admin_own_folder_rig.dart';
import '../../../support/talk_picker_host.dart';
import 'admin_start_wipe_copies_test.dart' show SlowFileStore;
import 'admin_talk_picture_card_test.dart' show expectPicture, sendPhoto;

class BrokenFileStore implements AdminFileStore {
  @override
  Future<List<AdminFileEntry>> load() async =>
      throw StateError('the list cannot be read');

  @override
  Future<void> save(List<AdminFileEntry> entries) async {}

  @override
  Future<void> clear() async {}
}

Future<(TalkPickerHost, String)> kept(
  WidgetTester t,
  OwnFolderPhone p, {
  required List<Override> extra,
}) async {
  final h = TalkPickerHost(root: p.files, extra: extra);
  await h.open(t);
  h.transfer.failNext = 1;
  await sendPhoto(t, h);
  await h.go(t);
  final path = h.transfer.asks.single.srcPath;
  expect(File(path).existsSync(), isTrue, reason: 'setup');
  expect(h.entries, hasLength(1), reason: 'setup');
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
  h.container.dispose();
  return (h, path);
}

Future<TalkPickerHost> notOwner(
  WidgetTester t,
  OwnFolderPhone p,
  AdminFileStore store,
) async {
  final again = TalkPickerHost(
    root: p.files,
    store: store,
    extra: p.extra,
    realEntry: true,
    listening: false,
  );
  again.repo.statusResult = const Ok<AdminStatus?>(null);
  await again.home(t);
  await again.go(t, 60);
  expect(again.repo.statusCalls, greaterThan(0), reason: 'setup');
  return again;
}

void main() {
  testWidgets(
    'the list cannot be read: the wipe deletes the own folder whole and nothing of the chat',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final (_, path) = await kept(t, p, extra: p.extra);
      expect(path, startsWith('${p.admin.path}/'), reason: 'setup');
      // The app lets the read error through; it must not stop the wipe.
      final errors = <Object>[];
      final started = Completer<TalkPickerHost>();
      runZonedGuarded(
        () async => started.complete(await notOwner(t, p, BrokenFileStore())),
        (e, _) {
          if (e is StateError) {
            errors.add(e);
          } else if (!started.isCompleted) {
            started.completeError(e);
          }
        },
      );
      final again = await started.future;
      expect(errors, isNotEmpty, reason: 'setup: the list was not readable');
      expect(File(path).existsSync(), isFalse);
      expect(p.copies, isEmpty);
      expect(p.admin.existsSync(), isFalse);
      expect(p.chatFile.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await again.close(t);
    },
  );

  testWidgets(
    'the list is damaged: the wipe deletes the own folder whole and nothing of the chat',
    (WidgetTester t) async {
      final p = OwnFolderPhone();
      final (old, path) = await kept(t, p, extra: p.extra);
      expect(path, startsWith('${p.admin.path}/'), reason: 'setup');
      const disk = FlutterSecureStorage();
      final all = (await t.runAsync(disk.readAll))!;
      expect(all, isNotEmpty, reason: 'setup: the list is on the phone');
      for (final k in all.keys) {
        await t.runAsync(() => disk.write(key: k, value: '[{"id": 7, broken'));
      }
      final again = await notOwner(t, p, old.store);
      expect(File(path).existsSync(), isFalse);
      expect(p.copies, isEmpty);
      expect(p.admin.existsSync(), isFalse);
      expect(p.chatFile.existsSync(), isTrue);
      expect(t.takeException(), isNull);
      await again.close(t);
    },
  );

  testWidgets('a copy in the old place still opens and the wipe deletes it', (
    WidgetTester t,
  ) async {
    final p = OwnFolderPhone();
    // A sent photo: the computer has it, the phone keeps its own copy.
    final first = TalkPickerHost(root: p.files);
    await first.open(t);
    await sendPhoto(t, first);
    await first.go(t);
    final path = first.entries.single.localPath!;
    expect(File(path).existsSync(), isTrue, reason: 'setup');
    expect(path, startsWith('${p.files.path}/'), reason: 'setup');
    expect(
      path.startsWith('${p.admin.path}/'),
      isFalse,
      reason: 'setup: the old place',
    );
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    first.container.dispose();
    final h = TalkPickerHost(root: p.files, store: first.store, extra: p.extra);
    await h.open(t);
    await h.go(t, 40);
    expect(h.entries, hasLength(1), reason: 'the row is still there');
    expectPicture();
    expect(File(path).existsSync(), isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    h.container.dispose();
    // The wipe starts while the list is still being read.
    final again = await notOwner(t, p, SlowFileStore(first.store));
    expect(File(path).existsSync(), isFalse);
    expect(p.chatFile.existsSync(), isTrue);
    expect(t.takeException(), isNull);
    await again.close(t);
  });
}

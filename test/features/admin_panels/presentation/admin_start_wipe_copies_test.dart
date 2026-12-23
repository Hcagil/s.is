import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_panels_repository.dart';
import 'package:sis/features/auth/domain/session_state.dart';

import '../../../support/disk_videos_fake.dart';
import '../../../support/talk_picker_host.dart';
import 'admin_talk_picker_video_test.dart' show diskHost, sendVideos;
import 'admin_talk_picture_card_test.dart' show sendPhoto;

typedef Left = ({TalkPickerHost h, List<String> kept});

/// The same stored list on a phone that needs a moment to read it: when the wipe
/// starts, only the stored list knows the copies, not the memory.
class SlowFileStore implements AdminFileStore {
  SlowFileStore(this.disk);
  final AdminFileStore disk;

  /// What happened, in order.
  final log = <String>[];

  @override
  Future<List<AdminFileEntry>> load() async {
    log.add('read');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final list = await disk.load();
    log.add('read done');
    return list;
  }

  @override
  Future<void> save(List<AdminFileEntry> entries) => disk.save(entries);

  @override
  Future<void> clear() {
    log.add('clear');
    return disk.clear();
  }
}

List<String> copies(Directory root) => [
  for (final f in root.listSync(recursive: true).whereType<File>()) f.path,
];

Future<Left> filled(WidgetTester t) async {
  final (h, v) = diskHost(['a', 'b']);
  await h.open(t);
  h.transfer.failNext = 1;
  await sendPhoto(t, h);
  final photo = h.transfer.asks.single.srcPath;
  await sendVideos(t, h);
  v.compressFail(0, const VideoFailedFailure());
  await h.go(t);
  h.transfer.failNext = 1;
  v.compressOk(1);
  await h.go(t);
  final kept = [
    photo,
    '${h.root.path}/videos/b/small.mp4',
    '${h.root.path}/videos/b/thumb.jpg',
  ];
  expect(h.entries, hasLength(3), reason: 'setup');
  expect(h.fileMessages, isEmpty, reason: 'setup');
  for (final p in kept) {
    expect(File(p).existsSync(), isTrue, reason: 'setup: $p');
  }
  expect(v.hasSource('a') && v.hasThumb('a'), isTrue, reason: 'setup');
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 6));
  h.container.dispose();
  return (h: h, kept: kept);
}

Future<TalkPickerHost> start(
  WidgetTester t,
  TalkPickerHost old,
  Result<AdminStatus?> answer, {
  bool confirmed = true,
}) async {
  final again = TalkPickerHost(
    root: old.root,
    store: SlowFileStore(old.store),
    videos: DiskVideosFake(old.root.path),
    realEntry: true,
    listening: false,
    session: Allowed(talkMember, confirmed: confirmed),
  );
  again.repo.statusResult = answer;
  await again.home(t);
  await again.go(t, 40);
  expect(again.unlock.calls, 0, reason: 'setup: the panels stayed closed');
  return again;
}

Future<void> nothingLeft(WidgetTester t, TalkPickerHost h) async {
  expect(copies(h.root), isEmpty);
  expect(await t.runAsync(h.store.load), isEmpty);
}

Future<void> allKept(
  WidgetTester t,
  TalkPickerHost h,
  List<String> kept,
) async {
  for (final p in kept) {
    expect(File(p).existsSync(), isTrue, reason: p);
  }
  expect(await t.runAsync(h.store.load), isNotEmpty);
}

void main() {
  testWidgets(
    'not the owner at the start: no copy of a photo or video is left',
    (WidgetTester t) async {
      final left = await filled(t);
      final again = await start(t, left.h, const Ok<AdminStatus?>(null));
      expect(again.repo.statusCalls, greaterThan(0), reason: 'setup');
      await nothingLeft(t, again);
      await again.close(t);
    },
  );

  testWidgets('unlinked at the start: no copy of a photo or video is left', (
    WidgetTester t,
  ) async {
    final left = await filled(t);
    final again = await start(
      t,
      left.h,
      const Ok<AdminStatus?>(AdminStatus(AdminLinkPhase.unlinked, epoch: 0)),
    );
    expect(again.repo.statusCalls, greaterThan(0), reason: 'setup');
    await nothingLeft(t, again);
    await again.close(t);
  });

  testWidgets('an error at the start deletes no copy', (WidgetTester t) async {
    final left = await filled(t);
    final again = await start(
      t,
      left.h,
      const Err<AdminStatus?>(NetworkFailure('no route')),
    );
    expect(again.repo.statusCalls, greaterThan(0), reason: 'setup');
    await allKept(t, again, left.kept);
    await again.close(t);
  });

  testWidgets(
    'not the owner while the session is not confirmed: nothing is deleted; once confirmed everything is',
    (WidgetTester t) async {
      final left = await filled(t);
      final again = await start(
        t,
        left.h,
        const Ok<AdminStatus?>(null),
        confirmed: false,
      );
      await allKept(t, again, left.kept);
      again.emit(const Allowed(talkMember));
      await again.go(t, 40);
      await nothingLeft(t, again);
      await again.close(t);
    },
  );
}

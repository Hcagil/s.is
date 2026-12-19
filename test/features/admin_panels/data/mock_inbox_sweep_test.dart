// test/features/admin_panels/data/mock_inbox_sweep_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/preview_mock_updater.dart';

void main() {
  late Directory tmp;
  late Directory inDir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sweep_');
    inDir = Directory('${tmp.path}/admin_files/in')
      ..createSync(recursive: true);
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  File old(String name) {
    final f = File('${inDir.path}/$name')..writeAsBytesSync([1]);
    f.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    return f;
  }

  test('untracked older files go, tracked and newer files stay', () async {
    final gone = old('gone.zip');
    final kept = old('kept.zip');
    final before = DateTime.now().subtract(const Duration(minutes: 1));
    final fresh = File('${inDir.path}/fresh.zip')..writeAsBytesSync([2]);

    await sweepUntrackedInbox(
      tracked: {kept.path},
      before: before,
      root: () async => tmp,
    );

    expect(gone.existsSync(), isFalse);
    expect(kept.existsSync(), isTrue);
    expect(fresh.existsSync(), isTrue);
  });

  test('subfolders and symlinks are ignored', () async {
    final sub = Directory('${inDir.path}/sub')..createSync();
    final inner = File('${sub.path}/x.zip')..writeAsBytesSync([3]);
    inner.setLastModifiedSync(
      DateTime.now().subtract(const Duration(hours: 1)),
    );

    final outside = File('${tmp.path}/outside.zip')..writeAsBytesSync([4]);
    outside.setLastModifiedSync(
      DateTime.now().subtract(const Duration(hours: 1)),
    );

    final link = Link('${inDir.path}/link.zip')..createSync(outside.path);

    await sweepUntrackedInbox(
      tracked: {},
      before: DateTime.now(),
      root: () async => tmp,
    );

    expect(sub.existsSync(), isTrue);
    expect(inner.existsSync(), isTrue);
    expect(link.existsSync(), isTrue);
    expect(outside.existsSync(), isTrue);
  });

  test('a missing inbox folder is fine', () async {
    final empty = Directory.systemTemp.createTempSync('sweep_none_');
    addTearDown(() => empty.deleteSync(recursive: true));

    await expectLater(
      sweepUntrackedInbox(
        tracked: {},
        before: DateTime.now(),
        root: () async => empty,
      ),
      completes,
    );
  });

  test('a file modified exactly at before is kept', () async {
    final f = File('${inDir.path}/edge.zip')..writeAsBytesSync([5]);
    final t = DateTime.now().subtract(const Duration(minutes: 5));
    f.setLastModifiedSync(t);

    await sweepUntrackedInbox(
      tracked: {},
      before: f.lastModifiedSync(),
      root: () async => tmp,
    );

    expect(f.existsSync(), isTrue);
  });
}

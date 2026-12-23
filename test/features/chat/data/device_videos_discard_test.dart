import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/flutter_device_videos.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../../support/file_fakes.dart' show DeviceFilesFake;

void main() {
  late Directory tmp;
  late Directory docs;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('discard');
    docs = Directory('${tmp.path}/docs')..createSync();
    Directory('${docs.path}/files').createSync();
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  String folder(String path) {
    Directory(path).createSync(recursive: true);
    File('$path/a.mov').writeAsStringSync('mov');
    File('$path/keep.txt').writeAsStringSync('keep');
    return path;
  }

  Future<void> discard(String dir, {Directory? root}) =>
      FlutterDeviceVideos(
        DeviceFilesFake(),
        root: () async => root ?? docs,
      ).discard(
        VideoSource(
          id: 'a',
          path: '$dir/a.mov',
          name: 'a.mov',
          size: 3,
          durationMs: 1000,
          width: 10,
          height: 10,
          thumbPath: '$dir/thumb.jpg',
        ),
      );

  test('the folder of a picked video inside the app is deleted', () async {
    final d = folder('${docs.path}/files/a');
    await discard(d);
    expect(Directory(d).existsSync(), isFalse);
    expect(Directory('${docs.path}/files').existsSync(), isTrue);
  });

  test(
    'inside the app when the documents folder itself is reached through a link',
    () async {
      Link('${tmp.path}/way').createSync(docs.path);
      final d = folder('${docs.path}/files/a');
      await discard(
        '${tmp.path}/way/files/a',
        root: Directory('${tmp.path}/way'),
      );
      expect(Directory(d).existsSync(), isFalse);
    },
  );

  final cases = <MapEntry<String, String Function()>>[
    MapEntry(
      'a folder elsewhere on the phone',
      () => folder('${tmp.path}/other/a'),
    ),
    MapEntry(
      'another folder of the documents',
      () => folder('${docs.path}/photos/a'),
    ),
    MapEntry(
      'a folder whose name only starts the same',
      () => folder('${docs.path}/files-old/a'),
    ),
    MapEntry('a way out with two dots', () {
      folder('${docs.path}/photos/a');
      return '${docs.path}/files/../photos/a';
    }),
    MapEntry('a link inside the app to a folder elsewhere', () {
      final real = folder('${tmp.path}/other/a');
      Link('${docs.path}/files/a').createSync(real);
      return '${docs.path}/files/a';
    }),
    MapEntry('a folder below a link to elsewhere', () {
      folder('${tmp.path}/other/a');
      Link('${docs.path}/files/x').createSync('${tmp.path}/other');
      return '${docs.path}/files/x/a';
    }),
    MapEntry(
      'the folder of all files itself',
      () => folder('${docs.path}/files'),
    ),
  ];

  for (final entry in cases) {
    test('nothing is deleted: ${entry.key}', () async {
      final dir = entry.value();
      await discard(dir);
      expect(File('$dir/keep.txt').existsSync(), isTrue);
      expect(File('$dir/a.mov').existsSync(), isTrue);
    });
  }

  test('a folder that is not there any more: no error', () async {
    await expectLater(discard('${docs.path}/files/gone'), completes);
  });
}

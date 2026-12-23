// test/features/admin_panels/application/admin_own_folder_wiring_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String path) => File(path).readAsStringSync();

void main() {
  final mainText = read('lib/main.dart');
  final code = mainText
      .replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '')
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(',)', ')');

  final records = <String, String>{
    'makes the own folder files/admin':
        "finaladminFiles=FlutterDeviceFiles(folder:'files/admin');",
    'gives Admin Panels the own folder for files':
        'adminDeviceFilesProvider.overrideWithValue(adminFiles)',
    'gives Admin Panels the own folder for videos': 'adminDeviceVideosProvider.overrideWithValue(FlutterDeviceVideos(adminFiles))',
    'gives Admin Panels the own folder for the video grid': 'adminVideoGalleryProvider.overrideWithValue(PhotoManagerVideoGallery(adminFiles))',
    'gives Admin Panels the real clearing':
        'adminCopiesClearProvider.overrideWithValue(adminFiles.clear)',
  };

  for (final entry in records.entries) {
    test('main.dart ${entry.key}', () {
      expect(code, contains(entry.value));
    });
  }

  test('the overrides are in the same scope as the other admin stores', () {
    final a = code.indexOf('adminCopiesClearProvider.overrideWithValue');
    final b = code.indexOf('adminFileStoreProvider.overrideWithValue');
    expect(a, greaterThanOrEqualTo(0));
    expect(b, greaterThanOrEqualTo(0));
    expect((a - b).abs(), lessThan(6000));
  });
}

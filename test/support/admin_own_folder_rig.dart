// test/support/admin_own_folder_rig.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/application/admin_copies.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/file_repository.dart';

import 'disk_videos_fake.dart';

/// The phone's file chooser over the real folder code of the app: only the chooser is scripted, where a copy lies is decided by the real class.
class ChooserOverRealFolder implements DeviceFiles {
  final real = FlutterDeviceFiles(folder: 'files/admin');

  /// The chooser answers when this completes; null: at once.
  Completer<void>? gate;

  /// The copy is already on the phone while the chooser still waits.
  bool copiedBeforeGate = false;

  @override
  Future<FilePick> pick() async {
    if (copiedBeforeGate) await _copy();
    final g = gate;
    if (g != null) await g.future;
    return FilePick(files: [await _copy()]);
  }

  Future<PickedFile> _copy() async {
    final path = await real.pathFor('picked1', 'Plan.pdf');
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync('%PDF');
    return PickedFile(
      id: 'picked1',
      path: path,
      name: 'Plan.pdf',
      mime: 'application/pdf',
      size: 4,
    );
  }

  @override
  Future<String?> storedPath(String messageId, String name) =>
      real.storedPath(messageId, name);

  @override
  Future<String> pathFor(String messageId, String name) =>
      real.pathFor(messageId, name);

  @override
  Future<bool> open(String path) => real.open(path);

  @override
  Future<void> clear() => real.clear();
}

/// A real documents folder with the chat's `files` and the own folder of Admin Panels in it.
class OwnFolderPhone {
  OwnFolderPhone() : docs = Directory.systemTemp.createTempSync('own_folder') {
    files.createSync();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_paths, (call) async => docs.path);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_paths, null);
      if (docs.existsSync()) docs.deleteSync(recursive: true);
    });
    chatFile = File('${files.path}/m1/Chat.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('chat');
  }

  static const _paths = MethodChannel('plugins.flutter.io/path_provider');

  final Directory docs;
  late final File chatFile;
  Directory get files => Directory('${docs.path}/files');
  Directory get admin => Directory('${docs.path}/files/admin');

  final chooser = ChooserOverRealFolder();
  late final videos = DiskVideosFake(admin.path);

  /// What the real start of the app gives Admin Panels.
  List<Override> get extra => [
    adminDeviceFilesProvider.overrideWithValue(chooser),
    adminDeviceVideosProvider.overrideWithValue(videos),
    adminCopiesClearProvider.overrideWithValue(chooser.real.clear),
  ];

  /// Every file below `files`, as a path from there; without the chat's own one.
  List<String> get copies => [
    if (files.existsSync())
      for (final f in files.listSync(recursive: true).whereType<File>())
        if (f.path != chatFile.path) f.path.substring(files.path.length + 1),
  ];
}

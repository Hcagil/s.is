@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import 'data/store/store_harness.dart';

late Directory app;

Future<(Phone, Directory, String, FileAttachmentCache)> boot() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final cacheDir = Directory('${app.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);
  final p = Phone(h.dir, key, [
    sessionControllerProvider.overrideWith(Session.new),
    attachmentCacheProvider.overrideWithValue(cache),
    deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
  ]);
  addTearDown(() => quit(p.c));

  final photo = Message(
    id: 'ph',
    conversationId: 'c1',
    senderId: 'u2',
    body: '',
    createdAt: DateTime.now(),
    attachmentPath: 'c1/only.png',
  );
  final shared = Message(
    id: 'sh',
    conversationId: 'c1',
    senderId: 'u2',
    body: '',
    createdAt: DateTime.now(),
    attachmentPath: 'x/shared.png',
  );
  final other = Message(
    id: 'sh2',
    conversationId: 'g1',
    senderId: 'u2',
    body: '',
    createdAt: DateTime.now(),
    attachmentPath: 'x/shared.png',
  );
  final doc = fileMessage('doc1');
  final gdoc = fileMessage('doc2', conversationId: 'g1');

  p.chat.history['c1'] = [...rows('zebrafish', 120), photo, shared, doc];
  p.chat.history['g1'] = [...rows('hiker', 2, conv: 'g1'), other, gdoc];

  await p.openC1();
  p.open('g1');
  await until(
    'g1 stored',
    () async =>
        (await p.store.newest('g1', limit: 500)).any((m) => m.id == 'doc2'),
  );
  p.open('c1');
  await until(
    'c1 stored',
    () async =>
        (await p.store.newest('c1', limit: 500)).any((m) => m.id == 'doc1'),
  );

  await cache.write('c1/only.png', Uint8List.fromList([1]));
  await cache.write('x/shared.png', Uint8List.fromList([1]));

  for (final id in ['doc1', 'doc2']) {
    final f = await FlutterDeviceFiles().pathFor(id, 'Cabin booking.pdf');
    File(f)
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
  }

  return (p, h.dir, key, cache);
}

Future<bool> fileThere(String id) async {
  final f = await FlutterDeviceFiles().pathFor(id, 'Cabin booking.pdf');
  return File(f).existsSync();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    app = await Directory.systemTemp.createTemp('files-');
    messenger.setMockMethodCallHandler(channel, (call) async {
      final d = Directory('${app.path}/${call.method}')
        ..createSync(recursive: true);
      return d.path;
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    if (app.existsSync()) app.deleteSync(recursive: true);
  });

  test('control: the other chat keeps its file and the shared photo', () async {
    final (p, _, _, cache) = await boot();
    await p.deleteC1();

    expect(await fileThere('doc2'), isTrue);
    expect(await cache.read('x/shared.png'), isNotNull);
  });

  test('the deleted chat downloaded photo is gone', () async {
    final (p, _, _, cache) = await boot();
    await p.deleteC1();

    expect(
      await cache.read('c1/only.png'),
      isNull,
      reason: 'photo of the deleted chat still in the folder',
    );
  });

  test('the deleted chat downloaded file is gone', () async {
    final (p, _, _, _) = await boot();
    await p.deleteC1();

    expect(
      await fileThere('doc1'),
      isFalse,
      reason: 'file of the deleted chat still on the phone',
    );
  });

  test('after a restart photo and file are still gone', () async {
    final (p, dir, key, cache) = await boot();
    await p.deleteC1();

    await quit(p.c);
    final q = Phone(dir, key, [
      sessionControllerProvider.overrideWith(Session.new),
      attachmentCacheProvider.overrideWithValue(cache),
      deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    ]);
    q.chat.conversationsResult = const Ok([chatG1]);
    addTearDown(() => quit(q.c));

    await q.c.read(sessionControllerProvider.future);
    await quiet();

    expect(
      await cache.read('c1/only.png'),
      isNull,
      reason: 'photo of the deleted chat still in the folder after restart',
    );
    expect(
      await fileThere('doc1'),
      isFalse,
      reason: 'file of the deleted chat still on the phone after restart',
    );
  });
}

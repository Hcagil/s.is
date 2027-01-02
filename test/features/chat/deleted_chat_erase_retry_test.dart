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
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import 'data/store/store_harness.dart';

late Directory app;
late Directory cacheDir;

FileAttachmentCache realCache() =>
    FileAttachmentCache(root: () async => cacheDir);

class FailingCache implements AttachmentCache {
  FailingCache(this.inner, this.failPath);
  final AttachmentCache inner;
  final String failPath;
  @override
  Future<Uint8List?> read(String path) => inner.read(path);
  @override
  Future<void> write(String path, Uint8List data) => inner.write(path, data);
  @override
  Future<void> clear() => inner.clear();
  @override
  Future<void> remove(String path) async {
    if (path == failPath) throw const FileSystemException('cannot delete');
    await inner.remove(path);
  }
}

Message photo(String id, String conv, String path) => Message(
  id: id,
  conversationId: conv,
  senderId: 'u2',
  body: '',
  createdAt: DateTime.now(),
  attachmentPath: path,
);

const chatC2 = Conversation(id: 'c2', other: bora);

Future<void> twoPhotos(Phone p) async {
  p.chat.history['c1'] = [
    ...rows('zebrafish', 60),
    photo('pc', 'c1', 'c1/only.png'),
  ];
  p.chat.history['c2'] = [
    ...rows('hiker', 2, conv: 'c2'),
    photo('pg', 'c2', 'c2/only.png'),
  ];
  p.chat.conversationsResult = const Ok([chatC1, chatC2]);
  await p.openC1();
  p.open('c2');
  await until(
    'c2 stored',
    () async => (await p.store.messageIds('c2')).contains('pg'),
  );
  await realCache().write('c1/only.png', Uint8List.fromList([1]));
  await realCache().write('c2/only.png', Uint8List.fromList([1]));
}

Future<void> deleteG1(Phone p) async {
  p.c.read(chatDeleteProvider.notifier).start([chatC2]);
  await until('c2 hidden', () => p.del.calls.contains('hide:c2'));
  await quiet();
}

Phone start(Directory dir, String key, AttachmentCache cache) {
  final p = Phone(dir, key, [
    sessionControllerProvider.overrideWith(Session.new),
    attachmentCacheProvider.overrideWithValue(cache),
    deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
  ]);
  addTearDown(() => quit(p.c));
  return p;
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

  test('a photo that cannot be deleted goes at the next start', () async {
    final h = await StoreHarness.create();
    final key = await h.newKey();
    cacheDir = Directory('${app.path}/cache')..createSync();
    final p = start(h.dir, key, realCache());
    p.chat.history['c1'] = [
      ...rows('zebrafish', 60),
      photo('pc', 'c1', 'c1/only.png'),
    ];
    await p.openC1();
    await realCache().write('c1/only.png', Uint8List.fromList([1]));
    final file = cacheDir.listSync(recursive: true).whereType<File>().single;
    final parent = file.parent.path;
    Process.runSync('chmod', ['555', parent]);
    addTearDown(() => Process.runSync('chmod', ['755', parent]));
    await p.deleteC1();
    expect(
      file.existsSync(),
      isTrue,
      reason: 'fixture: the delete must have failed',
    );
    Process.runSync('chmod', ['755', parent]);
    await quit(p.c);
    final q = start(h.dir, key, realCache());
    q.chat.conversationsResult = const Ok([chatG1]);
    await q.c.read(sessionControllerProvider.future);
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(
      file.existsSync(),
      isFalse,
      reason: 'the photo of the deleted chat was forgotten',
    );
  });

  test(
    'a note that always fails does not block the next one, c1 failing',
    () async {
      final h = await StoreHarness.create();
      final key = await h.newKey();
      cacheDir = Directory('${app.path}/cache')..createSync();
      final p = start(h.dir, key, FailingCache(realCache(), 'c1/only.png'));
      await twoPhotos(p);
      await p.deleteC1();
      await deleteG1(p);
      expect(
        await realCache().read('c2/only.png'),
        isNull,
        reason: 'the failing c1 note blocked g1',
      );
    },
  );

  test(
    'a note that always fails does not block the next one, g1 failing',
    () async {
      final h = await StoreHarness.create();
      final key = await h.newKey();
      cacheDir = Directory('${app.path}/cache')..createSync();
      final p = start(h.dir, key, FailingCache(realCache(), 'c2/only.png'));
      await twoPhotos(p);
      await deleteG1(p);
      await p.deleteC1();
      expect(
        await realCache().read('c1/only.png'),
        isNull,
        reason: 'the failing g1 note blocked c1',
      );
    },
  );
}

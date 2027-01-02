@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import 'data/store/store_harness.dart';

late Directory app;
late Directory cacheDir;

FileAttachmentCache realCache() =>
    FileAttachmentCache(root: () async => cacheDir);

class HungCache implements AttachmentCache {
  HungCache(this.inner);
  final AttachmentCache inner;
  @override
  Future<Uint8List?> read(String path) => inner.read(path);
  @override
  Future<void> write(String path, Uint8List data) => inner.write(path, data);
  @override
  Future<void> clear() => inner.clear();
  @override
  Future<void> remove(String path) => Completer<void>().future;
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

Future<Phone> restart(Phone p, Directory dir, String key) async {
  await quit(p.c);
  final q = start(dir, key, realCache());
  q.chat.conversationsResult = const Ok([chatG1]);
  await q.c.read(sessionControllerProvider.future);
  await Future<void>.delayed(const Duration(seconds: 3));
  return q;
}

Future<(Phone, Directory, String)> boot({bool hung = false}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final p = start(h.dir, key, hung ? HungCache(realCache()) : realCache());
  cacheDir = Directory('${app.path}/cache')..createSync();
  final photo = Message(
    id: 'ph',
    conversationId: 'c1',
    senderId: 'u2',
    body: '',
    createdAt: DateTime.now(),
    attachmentPath: 'c1/only.png',
  );
  final card = Message(
    id: 'cd',
    conversationId: 'c1',
    senderId: 'u2',
    body: 'link',
    createdAt: DateTime.now(),
    linkPreview: LinkPreview(
      url: Uri.parse('https://example.test'),
      title: 'T',
      description: null,
      site: null,
      imagePath: 'c1/card.jpg',
    ),
  );
  p.chat.history['c1'] = [
    ...rows('zebrafish', 60),
    photo,
    card,
    fileMessage('doc1'),
  ];
  await p.openC1();
  await until(
    'doc stored',
    () async => (await p.store.messageIds('c1')).contains('doc1'),
  );
  await realCache().write('c1/only.png', Uint8List.fromList([1]));
  await realCache().write('c1/only.png.s', Uint8List.fromList([1]));
  await realCache().write('c1/only.png.t', Uint8List.fromList([1]));
  await realCache().write('c1/card.jpg', Uint8List.fromList([1]));
  final path = await FlutterDeviceFiles().pathFor('doc1', 'Cabin booking.pdf');
  File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync('x');
  return (p, h.dir, key);
}

Future<bool> docThere() async =>
    File(await FlutterDeviceFiles().pathFor('doc1', 'Cabin booking.pdf'))
        .existsSync();

Future<bool> cached(String path) async => await realCache().read(path) != null;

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

  test(
    'an erase cut off after the database delete ends at the next start',
    () async {
      final (p, dir, key) = await boot(hung: true);
      await p.deleteC1();
      expect(await p.store.messageIds('c1'), isEmpty);
      expect(
        await cached('c1/only.png'),
        isTrue,
        reason: 'fixture: erase was cut off',
      );
      await restart(p, dir, key);
      expect(
        await cached('c1/only.png'),
        isFalse,
        reason: 'photo left after next start',
      );
      expect(await docThere(), isFalse, reason: 'file left after next start');
    },
  );

  test('small copies and the link card picture go', () async {
    final (p, _, _) = await boot();
    await p.deleteC1();
    for (final x in ['c1/only.png.s', 'c1/only.png.t', 'c1/card.jpg']) {
      expect(await cached(x), isFalse, reason: '$x left');
    }
  });

  test('a chat gone from the server list loses its files', () async {
    final (p, dir, key) = await boot();
    await restart(p, dir, key);
    expect(
      await cached('c1/only.png'),
      isFalse,
      reason: 'photo of the dropped chat left',
    );
    expect(await docThere(), isFalse, reason: 'file of the dropped chat left');
  });

  test('a waiting file keeps its folder', () async {
    final (p, _, _) = await boot();
    final path = await FlutterDeviceFiles().pathFor(
      'doc1',
      'Cabin booking.pdf',
    );
    await DriftSendQueueStore(p.store).save('u1', [
      QueuedRecord(
        id: 'doc1',
        conversationId: 'c1',
        createdAt: DateTime.now(),
        body: '',
        file: PickedFile(
          id: 'doc1',
          path: path,
          name: 'Cabin booking.pdf',
          mime: 'application/pdf',
          size: 1,
        ),
      ),
    ]);
    await p.deleteC1();
    expect(await cached('c1/only.png'), isFalse, reason: 'fixture: erase ran');
    expect(await docThere(), isTrue, reason: 'the waiting file was erased');
  });

  test('sibling: the same file with no waiting line is erased', () async {
    final (p, _, _) = await boot();
    await p.deleteC1();
    expect(await docThere(), isFalse);
  });
}

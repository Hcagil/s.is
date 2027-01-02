@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/attachment.dart';

import 'data/store/store_harness.dart';

import '../../support/deleted_chat_rig.dart';

import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';

late Directory app;

Message msg(
  String id,
  String senderId,
  DateTime at, {
  String? path,
  LinkPreview? card,
}) => Message(
  id: id,
  conversationId: 'c1',
  senderId: senderId,
  body: card == null ? '' : 'link',
  createdAt: at,
  attachmentPath: path,
  linkPreview: card,
);

Future<(Phone, Directory, String, FileAttachmentCache)> boot({
  String senderId = 'u2',
  Duration age = Duration.zero,
  AttachmentCache Function(AttachmentCache)? cacheWrap,
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final cacheDir = Directory('${app.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);
  final p = Phone(h.dir, key, [
    sessionControllerProvider.overrideWith(Session.new),
    attachmentCacheProvider.overrideWithValue(
      cacheWrap == null ? cache : cacheWrap(cache),
    ),
    deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
  ]);
  addTearDown(() => quit(p.c));

  final at = DateTime.now().subtract(age);
  p.chat.history['c1'] = [
    ...rows('zebrafish', 120),
    msg('ph', senderId, at, path: 'c1/only.png'),
    msg(
      'cd',
      senderId,
      at,
      card: LinkPreview(
        url: Uri.parse('https://example.test'),
        title: 'T',
        description: null,
        site: null,
        imagePath: 'c1/card.jpg',
      ),
    ),
    fileMessage('doc1', senderId: senderId, createdAt: at),
    msg('keep', senderId, at, path: 'c1/keep.png'),
    msg('sa', senderId, at, path: 'x/shared.png'),
    msg('sb', senderId, at, path: 'x/shared.png'),
  ];
  await p.openC1();
  await until('rows stored', () async {
    final ids = await p.store.messageIds('c1');
    return ids.contains('sb') && ids.contains('ph');
  });

  for (final path in [
    'c1/only.png',
    'c1/only.png.s',
    'c1/only.png.t',
    'c1/card.jpg',
    'c1/keep.png',
    'x/shared.png',
  ]) {
    await cache.write(path, Uint8List.fromList([1]));
  }
  final f = await FlutterDeviceFiles().pathFor('doc1', 'Cabin booking.pdf');
  File(f)
    ..createSync(recursive: true)
    ..writeAsStringSync('x');
  return (p, h.dir, key, cache);
}

Message gone(Message m, MessageDeletion d) => Message(
  id: m.id,
  conversationId: m.conversationId,
  senderId: m.senderId,
  body: '',
  createdAt: m.createdAt,
  deletion: d,
);

Future<void> feed(Phone p, List<Message> list) async {
  p.open('g1');
  await quiet();
  await p.c.read(storeSyncProvider).run();
  p.chat.feed = list;
  await p.c.read(storeSyncProvider).run();
  await quiet();
}

Message byId(Phone p, String id) =>
    p.chat.history['c1']!.firstWhere((m) => m.id == id);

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

  test('two removed messages of one page share a file: it goes', () async {
    final (p, _, _, cache) = await boot();
    await feed(p, [
      gone(byId(p, 'sa'), MessageDeletion.vanished),
      gone(byId(p, 'sb'), MessageDeletion.vanished),
    ]);
    expect(await cache.read('x/shared.png'), isNull);
  });

  test('a message that was not removed keeps the shared file', () async {
    final (p, _, _, cache) = await boot();
    final sc = msg('sc', 'u2', DateTime.now(), path: 'x/shared.png');
    await p.store.upsertAll([sc]);
    await feed(p, [
      gone(byId(p, 'sa'), MessageDeletion.vanished),
      gone(byId(p, 'sb'), MessageDeletion.vanished),
    ]);
    expect(await cache.read('x/shared.png'), isNotNull);
  });

  test('vanished and grey rows in one page', () async {
    final (p, _, _, cache) = await boot();
    await feed(p, [
      gone(byId(p, 'ph'), MessageDeletion.vanished),
      gone(byId(p, 'cd'), MessageDeletion.placeholder),
    ]);
    expect(await cache.read('c1/only.png'), isNull);
    expect(await cache.read('c1/card.jpg'), isNull);
    expect(await cache.read('c1/keep.png'), isNotNull);
  });

  test('one page over several chats', () async {
    final (p, _, _, cache) = await boot();
    await cache.write('g1/other.png', Uint8List.fromList([1]));
    final g = Message(
      id: 'gp',
      conversationId: 'g1',
      senderId: 'u2',
      body: '',
      createdAt: DateTime.now(),
      attachmentPath: 'g1/other.png',
    );
    await p.store.upsertAll([g]);
    await feed(p, [
      gone(byId(p, 'ph'), MessageDeletion.vanished),
      gone(g, MessageDeletion.vanished),
    ]);
    expect(await cache.read('c1/only.png'), isNull);
    expect(await cache.read('g1/other.png'), isNull);
    expect(await cache.read('c1/keep.png'), isNotNull);
  });
}

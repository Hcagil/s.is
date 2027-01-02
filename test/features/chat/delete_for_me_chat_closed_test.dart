@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/link_preview.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import 'data/store/store_harness.dart';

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

List<Message> targets(Phone p) => [
  for (final m in p.chat.history['c1']!)
    if (const ['ph', 'cd', 'doc1', 'sa'].contains(m.id)) m,
];

Future<List<String>> left(FileAttachmentCache cache) async => [
  for (final path in [
    'c1/only.png',
    'c1/only.png.s',
    'c1/only.png.t',
    'c1/card.jpg',
  ])
    if (await cache.read(path) != null) path,
  if (File(await FlutterDeviceFiles().pathFor('doc1', 'Cabin booking.pdf'))
      .existsSync())
    'doc1 file',
];

Future<bool> rowsGone(Phone p) async {
  final ids = await p.store.messageIds('c1');
  return !targets(p).any((m) => ids.contains(m.id));
}

Future<void> hideOne(Phone p, Message m, {required bool close}) async {
  final messages = p.messages;
  p.chat.holdWrite();
  final call = messages.hideForMe(m);
  await until('asked', () => p.chat.hidden.contains(m.id));
  if (close) p.open('g1');
  await quiet();
  p.chat.releaseWrite();
  await call;
  await quiet();
}

Future<Phone> restart(Phone p, Directory dir, String key, FileAttachmentCache cache) async {
  await quit(p.c);
  final q = Phone(dir, key, [
    sessionControllerProvider.overrideWith(Session.new),
    attachmentCacheProvider.overrideWithValue(cache),
    deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
  ]);
  addTearDown(() => quit(q.c));
  await q.c.read(sessionControllerProvider.future);
  await quiet();
  await quiet();
  return q;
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

  test('control: delete for me with the chat open removes the text', () async {
    final (p, _, _, cache) = await boot();
    final text = p.chat.history['c1']!
        .firstWhere((m) => m.id == 'zebrafish119');
    await hideOne(p, text, close: false);
    expect(await p.stored('c1'), isNot(contains('zebrafish 119')));
  });

  test('delete for me, chat closed before the yes: the text leaves the phone', () async {
    final (p, _, _, cache) = await boot();
    final text = p.chat.history['c1']!
        .firstWhere((m) => m.id == 'zebrafish119');
    await hideOne(p, text, close: true);
    expect(await p.stored('c1'), isNot(contains('zebrafish 119')));
    expect(await p.store.messageIds('c1'), isNot(contains('zebrafish119')));
  });

  test('control: delete for me with the chat open removes the photo files', () async {
    final (p, _, _, cache) = await boot();
    final m = p.chat.history['c1']!.firstWhere((m) => m.id == 'ph');
    await hideOne(p, m, close: false);
    for (final path in ['c1/only.png', 'c1/only.png.s', 'c1/only.png.t']) {
      expect(await cache.read(path), isNull, reason: path);
    }
    expect(await cache.read('c1/keep.png'), isNotNull);
  });

  test('delete for me, chat closed before the yes: the photo files leave the phone', () async {
    final (p, _, _, cache) = await boot();
    final m = p.chat.history['c1']!.firstWhere((m) => m.id == 'ph');
    await hideOne(p, m, close: true);
    for (final path in ['c1/only.png', 'c1/only.png.s', 'c1/only.png.t']) {
      expect(await cache.read(path), isNull, reason: path);
    }
    expect(await cache.read('c1/keep.png'), isNotNull);
  });

  test('delete for me, chat closed, then SIS closed and started again: the text is gone', () async {
    final (p, dir, key, cache) = await boot();
    final text = p.chat.history['c1']!
        .firstWhere((m) => m.id == 'zebrafish119');
    await hideOne(p, text, close: true);
    final q = await restart(p, dir, key, cache);
    expect(await q.stored('c1'), isNot(contains('zebrafish 119')));
    expect(await q.stored('c1'), contains('zebrafish 118'));
  });

  test('delete for me, chat closed, then SIS closed and started again: the photo files are gone', () async {
    final (p, dir, key, cache) = await boot();
    final m = p.chat.history['c1']!.firstWhere((m) => m.id == 'ph');
    await hideOne(p, m, close: true);
    final q = await restart(p, dir, key, cache);
    expect(await cache.read('c1/only.png'), isNull);
    expect(await cache.read('c1/keep.png'), isNotNull);
  });
}

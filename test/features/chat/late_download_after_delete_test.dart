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
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import 'data/store/store_harness.dart';

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Session;
import 'package:sis/features/chat/data/supabase_chat_repository.dart';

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

/// The messages that the tests remove from chat c1.
List<Message> targets(Phone p) => [
  for (final m in p.chat.history['c1']!)
    if (const ['ph', 'cd', 'doc1', 'sa'].contains(m.id)) m,
];

/// Which files of the removed messages are still on the phone.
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
  Future<FileAttachmentCache> run(bool remove) async {
    final (p, _, _, cache) = await boot();
    final late0 = msg('late', 'u2', DateTime.now(), path: 'c1/late.png');
    p.chat.history['c1']!.add(late0);
    p.chat.deliver(late0);
    await until(
      'late stored',
      () async => (await p.store.messageIds('c1')).contains('late'),
    );
    final wire = Wire();
    final f = SupabaseChatRepository(
      wire.client,
      cache: cache,
    ).attachmentBytes('c1/late.png');
    await until(
      'fixture: download reached the server',
      () => wire.log.any((l) => l.startsWith('GET')),
    );
    if (remove) {
      await p.messages.hideForMe(late0);
      await until(
        'row gone',
        () async => !(await p.store.messageIds('c1')).contains('late'),
      );
      await quiet();
    }
    wire.hold.complete();
    await f;
    await quiet();
    return cache;
  }

  test('removed while downloading: no file stays', () async {
    expect(await (await run(true)).read('c1/late.png'), isNull);
  });
  test('control: not removed, the file is kept', () async {
    expect(await (await run(false)).read('c1/late.png'), isNotNull);
  });
}

class Wire {
  final hold = Completer<void>();
  final log = <String>[];
  late final client = SupabaseClient(
    'http://supabase.test',
    'publishable-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((req) async {
      log.add('${req.method} ${Uri.decodeFull(req.url.path)}');
      if (req.method == 'GET') {
        await hold.future;
        return http.Response.bytes([1, 2, 3], 200, request: req);
      }
      return http.Response(
        jsonEncode(<Object>[]),
        200,
        request: req,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
}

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

// PART B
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

@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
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
import 'package:sis/features/chat/data/supabase_chat_file_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Session;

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

class Wire {
  Wire._(this.server) {
    server.listen((req) async {
      log.add('${req.method} ${Uri.decodeFull(req.uri.path)}');
      if (req.method == 'GET') {
        await hold.future;
        req.response.add([1, 2, 3]);
      } else {
        await req.drain<void>();
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'signedURL': '/object/sign/x?token=t'}));
      }
      await req.response.close();
    });
  }

  static Future<Wire> start() async =>
      Wire._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer server;
  final hold = Completer<void>();
  final log = <String>[];
  late final client = SupabaseClient(
    'http://127.0.0.1:${server.port}',
    'publishable-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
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

  Future<void> run(bool remove) async {
    final (p, _, _, cache) = await boot();
    final dest = await FlutterDeviceFiles().pathFor(
      'doc1',
      'Cabin booking.pdf',
    );
    // delete the file first
    File(dest).deleteSync();

    final wire = await Wire.start();
    addTearDown(() => wire.server.close(force: true));
    HttpOverrides.global = null;
    final f = SupabaseChatFileRepository(wire.client)
        .download('c1/doc1/Cabin booking.pdf', dest);

    await until(
      'download reached the server',
      () => wire.log.any((l) => l.startsWith('GET')),
    );

    if (remove) {
      final doc = p.chat.history['c1']!.firstWhere((m) => m.id == 'doc1');
      await p.messages.hideForMe(doc);
      await until(
        'row gone',
        () async => !(await p.store.messageIds('c1')).contains('doc1'),
      );
      await quiet();
    }

    wire.hold.complete();
    await f;
    await quiet();
  }

  test('removed while downloading: no file stays', () async {
    await run(true);
    final dest = await FlutterDeviceFiles().pathFor(
      'doc1',
      'Cabin booking.pdf',
    );
    expect(File(dest).existsSync(), isFalse);
    expect(File('$dest.part').existsSync(), isFalse);
  });

  test('control: not removed, the file is kept', () async {
    await run(false);
    final dest = await FlutterDeviceFiles().pathFor(
      'doc1',
      'Cabin booking.pdf',
    );
    expect(File(dest).existsSync(), isTrue);
  });
}

@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Session;
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/data/supabase_chat_file_repository.dart';

import '../../support/voice_fakes.dart';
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
  required Wire wire,
  String senderId = 'u2',
}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final cacheDir = Directory('${app.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);
  final p = Phone(h.dir, key, [
    sessionControllerProvider.overrideWith(Session.new),
    attachmentCacheProvider.overrideWithValue(cache),
    deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    ...voiceOverrides(),
    chatFileRepositoryProvider.overrideWithValue(
      SupabaseChatFileRepository(wire.client),
    ),
  ]);
  addTearDown(() => quit(p.c));

  final at = DateTime.now();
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

  // Add the voice message before opening the conversation
  p.chat.history['c1']!.add(
    Message(
      id: 'vn',
      conversationId: 'c1',
      senderId: senderId,
      body: '',
      createdAt: DateTime.now(),
      attachmentPath: 'c1/vn/Note.m4a',
      file: AttachedFile(
        name: 'Note.m4a',
        mime: voiceMime,
        size: 3,
        durationMs: 41000,
        waveform: '0123456789abcdef0123456789abcdef01234567',
      ),
    ),
  );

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

  List<File> sound() => app
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.contains('/vn/'))
      .toList();

  Message gone(Message m, MessageDeletion d) => Message(
    id: m.id,
    conversationId: m.conversationId,
    senderId: m.senderId,
    body: '',
    createdAt: m.createdAt,
    deletion: d,
  );

  Future<void> run(String? how) async {
    HttpOverrides.global = null;
    final wire = await Wire.start();
    addTearDown(() => wire.server.close(force: true));
    wire.hold.complete();
    final (p, _, _, _) = await boot(
      wire: wire,
      senderId: how == 'everyone' ? 'u1' : 'u2',
    );
    final m = p.chat.history['c1']!.last;
    p.c.listen(voicePlayerProvider, (_, _) {});
    unawaited(p.c.read(voicePlayerProvider.notifier).toggle(m));
    await until('sound downloaded', () => sound().isNotEmpty);
    await quiet();
    if (how == 'me') await p.messages.hideForMe(m);
    if (how == 'everyone') {
      await p.messages.deleteForEveryone(m);
      p.chat.deliver(gone(m, MessageDeletion.placeholder));
    }
    if (how == 'vanished') p.chat.deliver(gone(m, MessageDeletion.vanished));
    if (how != null) {
      await until('row removed', () async {
        final rows = await p.store.newest('c1', limit: 500);
        return !rows.any((r) => r.id == 'vn' && r.deletion == null);
      });
    }
    await quiet();
    expect(sound(), how == null ? isNotEmpty : isEmpty);
  }

  test('delete for me: the sound file is gone', () => run('me'));
  test('delete for everyone: the sound file is gone', () => run('everyone'));
  test('vanished: the sound file is gone', () => run('vanished'));
  test('control: not deleted, the sound file stays', () => run(null));
}

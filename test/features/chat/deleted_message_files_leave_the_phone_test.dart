@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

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
  test(
    'delete for me: the files of the removed messages leave the phone',
    () async {
      final (p, _, _, cache) = await boot();
      expect(await left(cache), hasLength(5), reason: 'fixture: files written');
      for (final m in targets(p)) {
        await p.messages.hideForMe(m);
      }
      await until('fixture: rows gone', () => rowsGone(p));
      await quiet();

      expect(
        await left(cache),
        isEmpty,
        reason: 'files of removed messages still on the phone',
      );
    },
  );

  test('delete for me: control, files of the other messages stay', () async {
    final (p, _, _, cache) = await boot();
    expect(await left(cache), hasLength(5), reason: 'fixture: files written');
    for (final m in targets(p)) {
      await p.messages.hideForMe(m);
    }
    await until('fixture: rows gone', () => rowsGone(p));
    await quiet();

    expect(await cache.read('c1/keep.png'), isNotNull);
    expect(
      await cache.read('x/shared.png'),
      isNotNull,
      reason: 'message sb still uses it',
    );
    expect(await p.store.messageIds('c1'), containsAll(['keep', 'sb']));
  });
  Message gone(Message m, MessageDeletion d) => Message(
    id: m.id,
    conversationId: m.conversationId,
    senderId: m.senderId,
    body: '',
    createdAt: m.createdAt,
    deletion: d,
  );

  void way(
    String name,
    Future<void> Function(Phone p, List<Message> t) remove, {
    String senderId = 'u2',
    Duration age = Duration.zero,
  }) {
    test('$name: the files of the removed messages leave the phone', () async {
      final (p, _, _, cache) = await boot(senderId: senderId, age: age);
      expect(await left(cache), hasLength(5), reason: 'fixture: files written');
      await remove(p, targets(p));
      await until('fixture: rows removed', () async {
        final ids = [for (final m in targets(p)) m.id];
        final now = await p.store.newest('c1', limit: 500);
        return !now.any((m) => ids.contains(m.id) && m.deletion == null);
      });
      await quiet();
      expect(
        await left(cache),
        isEmpty,
        reason: 'files of removed messages still on the phone',
      );
    });

    test('$name: control, files of the other messages stay', () async {
      final (p, _, _, cache) = await boot(senderId: senderId, age: age);
      expect(await left(cache), hasLength(5), reason: 'fixture: files written');
      await remove(p, targets(p));
      await until('fixture: rows removed', () async {
        final ids = [for (final m in targets(p)) m.id];
        final now = await p.store.newest('c1', limit: 500);
        return !now.any((m) => ids.contains(m.id) && m.deletion == null);
      });
      await quiet();
      expect(await cache.read('c1/keep.png'), isNotNull);
      expect(
        await cache.read('x/shared.png'),
        isNotNull,
        reason: 'message sb still uses it',
      );
      expect(await p.store.messageIds('c1'), containsAll(['keep', 'sb']));
    });
  }

  way('vanished message', (p, t) async {
    for (final m in t) {
      p.chat.deliver(gone(m, MessageDeletion.vanished));
    }
  });
  way('own delete, recent', (Phone p, List<Message> t) async {
    for (var m in t) {
      await p.messages.deleteForEveryone(m);
      p.chat.deliver(gone(m, MessageDeletion.vanished));
    }
  }, senderId: 'u1');
  way(
    'own delete, grey line',
    (Phone p, List<Message> t) async {
      for (var m in t) {
        await p.messages.deleteForEveryone(m);
      }
      for (var m in t) {
        p.chat.deliver(gone(m, MessageDeletion.placeholder));
      }
    },
    senderId: 'u1',
    age: const Duration(hours: 1),
  );
  way('removed by someone else, chat closed, grey line', (p, t) async {
    p.open('g1');
    await quiet();
    await p.c.read(storeSyncProvider).run();
    p.chat.feed = [for (final m in t) gone(m, MessageDeletion.placeholder)];
    await p.c.read(storeSyncProvider).run();
  });
  way('removed by someone else, chat closed, vanished', (p, t) async {
    p.open('g1');
    await quiet();
    await p.c.read(storeSyncProvider).run();
    p.chat.feed = [for (final m in t) gone(m, MessageDeletion.vanished)];
    await p.c.read(storeSyncProvider).run();
  });
  test('killed between removing the message and removing its files: they leave at the next start', () async {
    final (p, dir, key, cache) = await boot(cacheWrap: HungCache.new);
    for (final m in targets(p)) {
      await p.messages.hideForMe(m);
    }
    await until('fixture: rows removed', () => rowsGone(p));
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
    expect(
      await left(cache),
      isEmpty,
      reason:
          'files of removed messages still on the phone after the next start',
    );
  });

  test('removed, then the whole chat deleted: the files of the removed messages leave the phone', () async {
    final (p, _, _, cache) = await boot();
    await cache.write('g1/other.png', Uint8List.fromList([1]));
    for (final m in targets(p)) {
      await p.messages.hideForMe(m);
    }
    await until('fixture: rows removed', () => rowsGone(p));
    await p.deleteC1();
    expect(
      await left(cache),
      isEmpty,
      reason: 'files of removed messages still on the phone',
    );
  });

  test(
    'removed, then the whole chat deleted: control, another chat file stays',
    () async {
      final (p, _, _, cache) = await boot();
      await cache.write('g1/other.png', Uint8List.fromList([1]));
      for (final m in targets(p)) {
        await p.messages.hideForMe(m);
      }
      await until('fixture: rows removed', () => rowsGone(p));
      await p.deleteC1();
      expect(await cache.read('g1/other.png'), isNotNull);
    },
  );
  // PART A
  test('one photo that cannot be deleted does not keep the other files of the same chat', () async {
    final (p, _, _, cache) = await boot(
      cacheWrap: (c) => FailingCache(c, 'c1/only.png'),
    );
    await p.deleteC1();
    expect(
      await cache.read('c1/only.png'),
      isNotNull,
      reason: 'fixture: this delete must fail',
    );
    expect(await left(cache), ['c1/only.png']);
  });

  test('a half-written erase note is gone after the next start', () async {
    final (p, dir, key, cache) = await boot();
    final part = File('${dir.path}/queue_erase.json.part')
      ..writeAsStringSync('["c1/only.png"]');
    await quit(p.c);
    final q = Phone(
      dir,
      key,
      [
        sessionControllerProvider.overrideWith(Session.new),
        attachmentCacheProvider.overrideWithValue(cache),
        deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
      ],
      null,
      sendQueueStoreProvider.overrideWith(
        (ref) => DriftSendQueueStore(
          ref.watch(messageStoreProvider) as DriftMessageStore,
        ),
      ),
    );
    addTearDown(() => quit(q.c));
    await q.c.read(sessionControllerProvider.future);
    q.c.listen(sendQueueProvider, (_, _) {});
    await quiet();
    await quiet();
    expect(
      part.existsSync(),
      isFalse,
      reason: 'the half-written note with clear-text paths is still there',
    );
  });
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

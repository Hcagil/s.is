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
import 'package:sis/features/chat/data/store/drift_send_queue_store.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import '../../support/file_fakes.dart';
import 'data/store/store_harness.dart';

late Directory app;

Message photo(String id, String senderId, DateTime at) => Message(
      id: id,
      conversationId: 'c1',
      senderId: senderId,
      body: '',
      createdAt: at,
      attachmentPath: 'c1/$id.png',
    );

Future<Phone> boot({
  String senderId = 'u2',
  Duration age = Duration.zero,
}) async {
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

  final at = DateTime.now().subtract(age);
  p.chat.history['c1'] = [
    ...rows('zebrafish', 120),
    photo(gone, senderId, at),
    photo(other, senderId, at),
  ];
  await p.openC1();
  await until('stored', () async {
    final ids = await p.store.messageIds('c1');
    return ids.contains(gone) && ids.contains(other);
  });

  for (final id in [gone, other]) {
    picture(id)
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
  }
  return p;
}

File picture(String id) =>
    File('${app.path}/getTemporaryDirectory/notif/$id.jpg');

const gone = '00000000-0000-4000-8000-000000000001';
const other = '00000000-0000-4000-8000-000000000002';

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

  void way(
    String name,
    Future<void> Function(Phone p, Message target) act, {
    String senderId = 'u2',
    Duration age = Duration.zero,
  }) {
    test('$name: the notification picture is gone', () async {
      final p = await boot(senderId: senderId, age: age);
      expect(picture(gone).existsSync(), isTrue);
      expect(picture(other).existsSync(), isTrue);
      final target = p.chat.history['c1']!.firstWhere((m) => m.id == gone);
      await act(p, target);
      await quiet();
      await quiet();
      expect(
        (await p.store.newest('c1', limit: 500)).where(
          (m) => m.id == gone && m.attachmentPath != null,
        ),
        isEmpty,
        reason: 'the message itself was not deleted',
      );
      expect(picture(gone).existsSync(), isFalse);
    });

    test('$name: control, the other picture stays', () async {
      final p = await boot(senderId: senderId, age: age);
      expect(picture(gone).existsSync(), isTrue);
      expect(picture(other).existsSync(), isTrue);
      final target = p.chat.history['c1']!.firstWhere((m) => m.id == gone);
      await act(p, target);
      await quiet();
      await quiet();
      expect(picture(other).existsSync(), isTrue);
    });
  }

  way('delete for me', (p, t) async {
    await p.messages.hideForMe(t);
  });

  way('sender deletes for everyone, SIS open, chat open, grey line', (p, t) async {
    p.chat.deliver(
        Message(id: t.id, conversationId: t.conversationId, senderId: t.senderId,
            body: '', createdAt: t.createdAt, deletion: MessageDeletion.placeholder));
  }, senderId: 'u1', age: const Duration(hours: 1));

  way('sender deletes for everyone, SIS open, chat open, vanished', (p, t) async {
    p.chat.deliver(
        Message(id: t.id, conversationId: t.conversationId, senderId: t.senderId,
            body: '', createdAt: t.createdAt, deletion: MessageDeletion.vanished));
  });

  way('deleted while SIS was away, learned by catch-up', (p, t) async {
    p.open('g1');
    await quiet();
    await p.c.read(storeSyncProvider).run();
    p.chat.feed = [
      Message(id: t.id, conversationId: t.conversationId, senderId: t.senderId,
          body: '', createdAt: t.createdAt, deletion: MessageDeletion.vanished)
    ];
    await p.c.read(storeSyncProvider).run();
  });

  test('the whole chat deleted: the notification pictures are gone', () async {
    final p = await boot();
    await p.deleteC1();
    await quiet();
    expect(
      (await p.store.newest('c1', limit: 500)).where(
        (m) => m.id == gone && m.attachmentPath != null,
      ),
      isEmpty,
      reason: 'the message itself was not deleted',
    );
    expect(picture(gone).existsSync(), isFalse);
    expect(picture(other).existsSync(), isFalse);
  });
}

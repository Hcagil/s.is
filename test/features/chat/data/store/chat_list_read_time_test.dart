import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/data/store/drift_chat_list_snapshot_store.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/conversation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;
  late DriftMessageStore db;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('sis-support-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
          return call.method == 'getApplicationSupportDirectory'
              ? support.path
              : null;
        });
    FlutterSecureStorage.setMockInitialValues({});
    db = DriftMessageStore(
      ownerId: 'member-a',
      file: () async => File('${support.path}/sis_store.sqlite'),
      key: const StoreKey().loadOrCreate,
      deleteKey: () async {},
    );
  });

  tearDown(() async {
    await db.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    await support.delete(recursive: true);
  });

  Future<Map<String, Object?>> saved(Conversation c) async {
    await DriftChatListSnapshotStore(db).save('member-a', [c]);
    final root = jsonDecode(
      File('${support.path}/chat_list.json').readAsStringSync(),
    ) as Map<String, Object?>;
    return ((root['list']! as List).single as Map).cast<String, Object?>();
  }

  Conversation chat({
    int unread = 0,
    bool marked = false,
    DateTime? at,
    bool noTime = false,
    String from = 'u2',
  }) {
    final sent = DateTime.utc(2026, 9, 22, 12, 30, 15, 123, 456);
    return Conversation(
      id: 'c1',
      title: 'Team',
      lastMessage: 'secret words',
      lastMessageAt: noTime ? null : (at ?? sent),
      lastSenderId: from,
      unread: unread,
      markedUnread: marked,
    );
  }

  test('nothing unread: the time of the newest message', () async {
    final sent = DateTime.utc(2026, 9, 22, 12, 30, 15, 123, 456);
    final row = await saved(chat());
    expect(row['readAt'], sent.millisecondsSinceEpoch);
  });

  test('the same moment as a local time gives the same number', () async {
    final sent = DateTime.utc(2026, 9, 22, 12, 30, 15, 123, 456);
    final row = await saved(chat(at: sent.toLocal()));
    expect(row['readAt'], sent.millisecondsSinceEpoch);
  });

  test('unread: no time', () async {
    final row = await saved(chat(unread: 1));
    expect(row.containsKey('readAt'), false);
  });

  test('marked unread by hand: no time', () async {
    final row = await saved(chat(marked: true));
    expect(row.containsKey('readAt'), false);
  });

  test('no message yet: no time', () async {
    final row = await saved(chat(noTime: true));
    expect(row.containsKey('readAt'), false);
  });

  test('a read chat that gets a new message loses its time, and gets the new one when read', () async {
    final sent = DateTime.utc(2026, 9, 22, 12, 30, 15, 123, 456);
    final later = sent.add(const Duration(minutes: 5));
    await saved(chat());
    var row = await saved(chat(unread: 1, at: later));
    expect(row.containsKey('readAt'), false);
    row = await saved(chat(at: later));
    expect(row['readAt'], later.millisecondsSinceEpoch);
  });

  test('read on another device: the list from the server says nothing unread, and the time follows', () async {
    final sent = DateTime.utc(2026, 9, 22, 12, 30, 15, 123, 456);
    var row = await saved(chat(unread: 3));
    expect(row.containsKey('readAt'), false);
    row = await saved(chat());
    expect(row['readAt'], sent.millisecondsSinceEpoch);
  });

  test('the file holds no message text', () async {
    await saved(chat());
    final text = File('${support.path}/chat_list.json').readAsStringSync();
    expect(text.contains('secret words'), false);
  });

  group('my own message is not a read', () {
    // Bob writes at 10:00 while this phone is offline; my waiting message
    // goes out at 10:01. The late push of 10:00 was never read and must show.
    final sent = DateTime.utc(2026, 9, 22, 12, 30, 15, 123, 456);
    final late = sent.add(const Duration(minutes: 60));
    final mine = sent.add(const Duration(minutes: 61));

    void expectNotRead(Map<String, Object?> row, DateTime at) {
      final readAt = row['readAt'] as int?;
      expect(
        readAt == null || readAt < at.millisecondsSinceEpoch,
        isTrue,
        reason: 'read up to $readAt',
      );
    }

    test('my message goes out before the late one arrives', () async {
      await saved(chat());
      final row = await saved(chat(at: mine, from: 'member-a'));
      expectNotRead(row, late);
    });

    test('my message goes out after the late one arrived unread', () async {
      await saved(chat());
      await saved(chat(at: late, unread: 1));
      final row = await saved(chat(at: mine, from: 'member-a', unread: 1));
      expectNotRead(row, late);
    });

    test('my message is the newest at the first save', () async {
      final row = await saved(chat(at: mine, from: 'member-a'));
      expectNotRead(row, late);
    });
  });
}

@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:sis/core/failure.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/file_attachment_cache.dart';
import 'package:sis/features/chat/data/flutter_device_files.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import 'data/store/store_harness.dart';

/// Counts full scans of stored photo rows.
class ScanCounter extends QueryInterceptor {
  bool on = false;
  int scans = 0;
  bool failWrites = false;

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failWrites) throw StateError('write failed');
    return super.runInsert(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failWrites) throw StateError('write failed');
    return super.runUpdate(executor, statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failWrites) throw StateError('write failed');
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failWrites) throw StateError('write failed');
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    if (failWrites) throw StateError('write failed');
    return super.runBatched(executor, statements);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    if (!on) return rows;
    int bystanderCount = 0;
    for (final row in rows) {
      for (final v in row.values) {
        final str = v is List<int>
            ? String.fromCharCodes(v)
            : v?.toString() ?? '';
        if (str.contains('bystander/')) {
          bystanderCount++;
          break;
        }
      }
    }
    if (bystanderCount >= 20) {
      scans++;
    }
    return rows;
  }
}

Future<(int, Duration)> syncVanished(int vanished, int kept) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final counter = ScanCounter();

  final cacheDir = Directory('${h.dir.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);

  final p = Phone(
    h.dir,
    key,
    [
      sessionControllerProvider.overrideWith(Session.new),
      attachmentCacheProvider.overrideWithValue(cache),
      deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    ],
    (real) => DriftMessageStore(
      ownerId: 'u1',
      file: () async => storeFileIn(h.dir),
      key: () async => key,
      deleteKey: () async {},
      interceptor: counter,
    ),
  );
  addTearDown(() => quit(p.c));

  final at = DateTime.now();
  Message photo(String id, String conv, String path) => Message(
    id: id,
    conversationId: conv,
    senderId: 'u2',
    body: '',
    createdAt: at,
    attachmentPath: path,
  );
  final gone = [
    for (var i = 0; i < vanished; i++) photo('v$i', 'c1', 'c1/v$i.png'),
  ];
  final others = [
    for (var i = 0; i < kept; i++) photo('b$i', 'g1', 'bystander/$i.png'),
  ];
  p.chat.history['c1'] = [...rows('zebrafish', 60), ...gone];
  p.chat.history['g1'] = others;

  await p.openC1();
  await p.store.upsertAll(others);
  await p.store.upsertAll(gone);

  p.open('g1');
  await quiet();
  await p.c.read(storeSyncProvider).run();
  await quiet();

  expect(
    await p.store.messageIds('g1'),
    containsAll([for (final m in others) m.id]),
    reason: 'fixture: kept rows stored',
  );
  expect(
    await p.store.messageIds('c1'),
    containsAll([for (final m in gone) m.id]),
    reason: 'fixture: rows stored',
  );

  p.chat.feed = [
    for (final m in gone)
      Message(
        id: m.id,
        conversationId: 'c1',
        senderId: m.senderId,
        body: '',
        createdAt: m.createdAt,
        deletion: MessageDeletion.vanished,
      ),
  ];

  counter.on = true;
  final watch = Stopwatch()..start();
  await p.c.read(storeSyncProvider).run();
  watch.stop();
  counter.on = false;

  final left = await p.store.newest('c1', limit: 5000);
  expect(
    left.where((m) => m.deletion == null && m.id.startsWith('v')),
    isEmpty,
    reason: 'fixture: removed',
  );

  return (counter.scans, watch.elapsed);
}

Future<void> openChatVanished() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final counter = ScanCounter();
  final cacheDir = Directory('${h.dir.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);
  final p = Phone(
    h.dir,
    key,
    [
      sessionControllerProvider.overrideWith(Session.new),
      attachmentCacheProvider.overrideWithValue(cache),
      deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    ],
    (real) => DriftMessageStore(
      ownerId: 'u1',
      file: () async => storeFileIn(h.dir),
      key: () async => key,
      deleteKey: () async {},
      interceptor: counter,
    ),
  );
  addTearDown(() => quit(p.c));

  final at = DateTime.now();
  Message photo(String id, String conv, String path) => Message(
    id: id,
    conversationId: conv,
    senderId: 'u2',
    body: '',
    createdAt: at,
    attachmentPath: path,
  );
  final gone = [
    for (var i = 0; i < 4; i++) photo('v$i', 'c1', 'c1/v$i.png'),
    photo('v4', 'c1', 'x/shared.png'),
  ];
  final keeper = photo('keep', 'c1', 'x/shared.png');
  final others = [
    for (var i = 0; i < 20; i++) photo('b$i', 'g1', 'bystander/$i.png'),
  ];
  final paths = [for (var i = 0; i < 4; i++) 'c1/v$i.png'];
  p.chat.history['c1'] = [...rows('zebrafish', 60), ...gone, keeper];
  p.chat.history['g1'] = others;

  await p.openC1();
  await p.store.upsertAll(others);
  await p.store.upsertAll([...gone, keeper]);
  for (final path in [...paths, 'x/shared.png']) {
    await cache.write(path, Uint8List.fromList([1]));
  }
  await quiet();

  p.chat.history['c1'] = [
    ...rows('zebrafish', 60),
    for (final m in gone)
      Message(
        id: m.id,
        conversationId: 'c1',
        senderId: m.senderId,
        body: '',
        createdAt: m.createdAt,
        deletion: MessageDeletion.vanished,
      ),
    keeper,
  ];

  counter.on = true;
  p.messages.catchUp();
  await quiet();
  await quiet();
  counter.on = false;

  // ignore: avoid_print
  print('open chat vanished scans: ${counter.scans}');

  for (final path in paths) {
    expect(
      await cache.read(path),
      isNull,
      reason: 'file of a vanished message still on the phone',
    );
  }
  expect(
    await cache.read('x/shared.png'),
    isNotNull,
    reason: 'message keep still uses it',
  );
  expect(
    counter.scans,
    greaterThanOrEqualTo(1),
    reason: 'fixture: the counter sees the scan',
  );
  expect(
    counter.scans,
    lessThanOrEqualTo(1),
    reason: 'one scan of all stored photo rows per page',
  );
}

Future<void> olderPageVanished({required bool failFirst}) async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final counter = ScanCounter();
  final cacheDir = Directory('${h.dir.path}/cache')..createSync();
  final cache = FileAttachmentCache(root: () async => cacheDir);
  final p = Phone(
    h.dir,
    key,
    [
      sessionControllerProvider.overrideWith(Session.new),
      attachmentCacheProvider.overrideWithValue(cache),
      deviceFilesProvider.overrideWithValue(FlutterDeviceFiles()),
    ],
    (real) => DriftMessageStore(
      ownerId: 'u1',
      file: () async => storeFileIn(h.dir),
      key: () async => key,
      deleteKey: () async {},
      interceptor: counter,
    ),
  );
  addTearDown(() => quit(p.c));

  final at = DateTime.utc(2025, 6, 1);
  Message photo(String id, String conv, String path) => Message(
    id: id,
    conversationId: conv,
    senderId: 'u1',
    body: '',
    createdAt: at,
    attachmentPath: path,
  );
  final gone = [
    for (var i = 0; i < 4; i++) photo('v$i', 'c1', 'c1/v$i.png'),
    photo('v4', 'c1', 'x/shared.png'),
  ];
  final keeper = photo('keep', 'c1', 'x/shared.png');
  final others = [
    for (var i = 0; i < 20; i++) photo('b$i', 'g1', 'bystander/$i.png'),
  ];
  final paths = [for (var i = 0; i < 4; i++) 'c1/v$i.png'];
  p.chat.history['c1'] = rows('zebrafish', 120);
  p.chat.history['g1'] = others;

  await p.openC1();
  await p.store.upsertAll(others);
  await p.store.upsertAll([...gone, keeper]);
  for (final path in [...paths, 'x/shared.png']) {
    await cache.write(path, Uint8List.fromList([1]));
  }
  await quiet();

  final older = [
    for (var i = 0; i < 10; i++)
      Message(
        id: 'old$i',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'old $i',
        createdAt: DateTime.utc(2025, 12, 1).add(Duration(minutes: i)),
      ),
  ];
  p.chat.messagesAroundResult = Ok([
    for (final m in gone)
      Message(
        id: m.id,
        conversationId: 'c1',
        senderId: m.senderId,
        body: '',
        createdAt: m.createdAt,
        deletion: MessageDeletion.vanished,
      ),
    ...older,
  ]);
  p.chat.calls.clear();

  if (failFirst) {
    counter.failWrites = true;
    await p.messages.loadOlder();
    await quiet();
    counter.failWrites = false;
    expect(
      await p.store.messageIds('c1'),
      containsAll(['v0', 'v1', 'v2', 'v3', 'v4']),
      reason: 'failed write keeps the vanished rows',
    );
    expect(await cache.read('c1/v0.png'), isNotNull);
    expect(
      p.chat.calls.any((c) => c.startsWith('around:c1')),
      isTrue,
      reason: 'fixture: server asked',
    );
    // The short page ended paging for this visit: the next try is the next visit.
    p.open('g1');
    await quiet();
    p.open('c1');
    await quiet();
    p.chat.calls.clear();
  }

  counter.on = true;
  await p.messages.loadOlder();
  await quiet();
  await quiet();
  counter.on = false;

  expect(
    p.chat.calls.any((c) => c.startsWith('around:c1')),
    isTrue,
    reason: 'fixture: server asked',
  );
  for (final id in ['v0', 'v1', 'v2', 'v3', 'v4']) {
    expect(await p.store.messageIds('c1'), isNot(contains(id)));
  }
  expect(await p.store.messageIds('c1'), contains('keep'));
  for (final path in paths) {
    expect(
      await cache.read(path),
      isNull,
      reason: 'file of a vanished message still on the phone',
    );
  }
  expect(
    await cache.read('x/shared.png'),
    isNotNull,
    reason: 'message keep still uses it',
  );
  if (!failFirst) {
    expect(counter.scans, 1, reason: 'one scan of stored photo rows per page');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory app;

  setUp(() async {
    app = await Directory.systemTemp.createTemp('scan-');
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
    'open chat: one page with 5 vanished photo messages scans the stored photos at most once',
    openChatVanished,
  );

  test(
    'older page: vanished photos scan the stored photos once and leave the phone',
    () => olderPageVanished(failFirst: false),
  );

  test(
    'older page: a failed write keeps the vanished rows, the next try removes them',
    () => olderPageVanished(failFirst: true),
  );

  test('one sync page with 5 vanished photo messages scans the stored photos at most once', () async {
    final (scans, _) = await syncVanished(5, 20);
    // ignore: avoid_print
    print('sync vanished scans: $scans');
    expect(
      scans,
      greaterThanOrEqualTo(1),
      reason: 'fixture: the counter sees the scan',
    );
    expect(
      scans,
      lessThanOrEqualTo(1),
      reason: 'one scan of all stored photo rows per page',
    );
  });
}

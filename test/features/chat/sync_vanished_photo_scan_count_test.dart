@Timeout(Duration(minutes: 10))
library;

import 'dart:io';

import 'package:drift/drift.dart';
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

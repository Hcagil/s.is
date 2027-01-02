import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/sticker.dart';
import 'package:sis/features/chat/domain/video.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

const bob = Member(userId: 'ub', displayName: 'Bob Stone');
Finder byKey(String k) => find.byKey(ValueKey(k));
Finder text(String s) => find.textContaining(s, findRichText: true);

void main() {
  late Directory dir;
  late String key;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('offline');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Message old(String id, String body, int min) => Message(
    id: id,
    conversationId: 'c1',
    senderId: 'ub',
    body: body,
    createdAt: DateTime.now().toUtc().subtract(Duration(minutes: min)),
  );

  Future<NetChat> start(WidgetTester t, Net net, {List<Message>? history}) =>
      startApp(
        t,
        net: net,
        dir: dir,
        key: key,
        rows: [
          Conversation(
            id: 'c1',
            other: bob,
            lastMessage: 'old two',
            lastMessageAt: DateTime.now().toUtc().subtract(
              const Duration(minutes: 5),
            ),
            lastSenderId: 'ub',
          ),
        ],
        history: history ?? [old('h1', 'old one', 10), old('h2', 'old two', 5)],
      );

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
    await hop(t);
  }

  Future<void> open(WidgetTester t) async {
    // The stored rows open over real time: wait for the row, not a time.
    for (
      var i = 0;
      i < 50 && byKey('conversation-c1').evaluate().isEmpty;
      i++
    ) {
      await hop(t);
    }
    await t.tap(byKey('conversation-c1'));
    await hop(t);
  }

  Future<List<String>> closeWithWaiting(
    WidgetTester t, {
    List<Message>? history,
  }) async {
    final net = Net();
    await start(t, net, history: history);
    await open(t);
    if (history == null) {
      for (var i = 0; i < 60 && text('old two').evaluate().isEmpty; i++) {
        await hop(t);
      }
      expect(text('old two'), findsWidgets);
    }
    net.up = false;
    final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
    final q = c.read(sendQueueProvider.notifier);
    await hop(t);
    q.enqueue('c1', body: 'waiting a1');
    await hop(t);
    q.enqueue('c1', body: 'waiting a2');
    await hop(t);
    q.enqueuePhotos('c1', [
      PickedImage(
        bytes: Uint8List.fromList([1, 2, 3]),
        contentType: 'image/png',
        extension: 'png',
      ),
    ]);
    await hop(t);
    q.enqueueSticker('c1', starterStickerId(1));
    await hop(t);
    File('${dir.path}/v1.mov').writeAsStringSync('x');
    File('${dir.path}/v1.jpg').writeAsStringSync('x');
    q.enqueueVideo(
      'c1',
      VideoSource(
        id: 'v1',
        path: '${dir.path}/v1.mov',
        name: 'Beach day.mov',
        size: 3,
        durationMs: 41000,
        width: 1920,
        height: 1080,
        thumbPath: '${dir.path}/v1.jpg',
      ),
    );
    await hop(t);
    q.enqueue('c1', body: 'reply b1', replyTo: old('h2', 'old two', 5));
    await hop(t);
    final ids = [for (final m in c.read(sendQueueProvider)['c1']!) m.id];
    expect(ids, hasLength(6));
    // A waiting message survives the close only once it is on disk.
    final store = c.read(sendQueueStoreProvider);
    var written = 0;
    for (var i = 0; i < 60 && written < ids.length; i++) {
      store.load('u1').then((rows) => written = rows.length);
      await hop(t);
    }
    expect(written, ids.length, reason: 'not all waiting messages on disk');
    await close(t);
    return ids;
  }

  Future<void> wait(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  Net dead() => Net()
    ..up = false
    ..failAfter = const Duration(seconds: 1);

  void expectInOrder(WidgetTester t, List<String> ids) {
    for (final id in ids) {
      expect(byKey('message-$id'), findsOneWidget, reason: id);
    }
    final ys = [for (final id in ids) t.getTopLeft(byKey('message-$id')).dy];
    expect(ys, [...ys]..sort());
  }

  testWidgets(
    'two minutes offline: stored and waiting messages stay, no error page',
    (t) async {
      final ids = await closeWithWaiting(t);
      await start(t, dead());
      await open(t);
      await wait(t, 120);
      expect(text('old two'), findsWidgets);
      expectInOrder(t, ids);
      expect(text('Bağlantı yok'), findsNothing);
      await close(t);
    },
  );

  testWidgets('only waiting messages: the bubbles, no error page', (t) async {
    final ids = await closeWithWaiting(t, history: const []);
    await start(t, dead(), history: const []);
    await open(t);
    await wait(t, 40);
    expectInOrder(t, ids);
    expect(text('Bağlantı yok'), findsNothing);
    await close(t);
  });

  testWidgets('nothing stored and nothing waiting: the error page comes', (
    t,
  ) async {
    // The history is never read, so nothing of the chat gets onto the phone.
    final net = Net()..noHistory = true;
    await start(t, net, history: const []);
    await listStored(t);
    await close(t);
    await start(t, dead(), history: const []);
    await open(t);
    await wait(t, 120);
    expect(text('Bağlantı yok'), findsWidgets);
    await close(t);
  });

  testWidgets('back online: every message once, sent and shown in order', (
    t,
  ) async {
    final ids = await closeWithWaiting(t);
    final net = dead();
    await start(t, net);
    await open(t);
    await wait(t, 3);
    net.restore();
    // Each send is an event, not a time: under load the disk and the queue
    // take longer than any fixed number of pumps. The cap is real time.
    final sw = Stopwatch()..start();
    while (net.sent.length < ids.length &&
        sw.elapsed < const Duration(seconds: 90)) {
      await wait(t, 1);
    }
    await wait(t, 10);
    expect(net.sent, ids, reason: 'the server got them out of order');
    expectInOrder(t, ids);
    await close(t);
  });

  for (final failAfter in <Duration?>[null, const Duration(seconds: 1)]) {
    group(
      failAfter == null
          ? 'network never answers'
          : 'network fails after a while',
      () {
        testWidgets('every waiting message stands in the chat, in order', (
          WidgetTester t,
        ) async {
          final ids = await closeWithWaiting(t);
          final net = Net()
            ..up = false
            ..failAfter = failAfter;
          await start(t, net);
          await open(t);
          await wait(t, 3);
          for (final id in ids) {
            expect(byKey('message-$id'), findsOneWidget, reason: id);
          }
          final ys = [
            for (final id in ids) t.getTopLeft(byKey('message-$id')).dy,
          ];
          expect(ys, [...ys]..sort());
          await close(t);
        });
      },
    );
  }
}

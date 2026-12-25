import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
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

  Future<void> start(WidgetTester t, Net net) => startApp(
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
    history: [old('h1', 'old one', 10), old('h2', 'old two', 5)],
  );

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
    await hop(t);
  }

  Future<void> open(WidgetTester t) async {
    await t.tap(byKey('conversation-c1'));
    await hop(t);
  }

  Future<List<String>> closeWithWaiting(WidgetTester t) async {
    final net = Net();
    await start(t, net);
    await open(t);
    expect(text('old two'), findsWidgets);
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
    await close(t);
    return ids;
  }

  for (final failAfter in <Duration?>[null, const Duration(seconds: 20)]) {
    group(
      failAfter == null
          ? 'network never answers'
          : 'network fails after a while',
      () {
        testWidgets('the list shows the newest waiting message', (
          WidgetTester t,
        ) async {
          await closeWithWaiting(t);
          final net = Net()
            ..up = false
            ..failAfter = failAfter;
          await start(t, net);
          expect(
            find.descendant(
              of: byKey('conversation-c1'),
              matching: text('reply b1'),
            ),
            findsOneWidget,
          );
          await close(t);
        });

        testWidgets('every waiting message stands in the chat, in order', (
          WidgetTester t,
        ) async {
          final ids = await closeWithWaiting(t);
          final net = Net()
            ..up = false
            ..failAfter = failAfter;
          await start(t, net);
          await open(t);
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

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/app/sis_app.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/application/share_controller.dart';
import 'package:sis/features/chat/data/store/store_key.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';
import 'package:sis/features/chat/domain/shared_content.dart';

import '../../support/offline_app.dart';
import '../../support/offline_net.dart';

class _Intake implements ShareIntake {
  final arrived = StreamController<void>.broadcast();
  int photosRead = 0;
  @override
  Future<SharedContent?> take() async => null;
  @override
  Stream<void> get arrivals => arrived.stream;
  @override
  Future<PickedImage?> readPhoto(SharedItem item) async {
    photosRead++;
    return PickedImage(
      bytes: Uint8List.fromList([1, 2, 3]),
      contentType: 'image/png',
      extension: 'png',
    );
  }

  @override
  Future<void> discard(SharedContent content) async {}
}

void main() {
  late Directory dir;
  late String key;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('share');
    FlutterSecureStorage.setMockInitialValues({});
    key = await const StoreKey().loadOrCreate();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets(
    'a shared text for two chats is saved for both before the first photo is uploaded',
    (WidgetTester t) async {
      final net = Net();
      final intake = _Intake();
      SendQueueStore? store;

      await startApp(
        t,
        net: net,
        dir: dir,
        key: key,
        share: intake,
        wrapQueue: (s) => store = s,
        history: const [],
        rows: [
          Conversation(
            id: 'c1',
            other: const Member(userId: 'ub', displayName: 'Bob Stone'),
            lastMessage: 'hi',
            lastMessageAt: DateTime.now().toUtc(),
            lastSenderId: 'ub',
          ),
          Conversation(
            id: 'c2',
            other: const Member(userId: 'uc', displayName: 'Cara Lee'),
            lastMessage: 'yo',
            lastMessageAt: DateTime.now().toUtc(),
            lastSenderId: 'uc',
          ),
        ],
      );

      await listShown(t);
      // Every upload now hangs: the first photo never finishes.
      net.up = false;
      final c = ProviderScope.containerOf(t.element(find.byType(SisApp)));
      File('${dir.path}/p.png').writeAsBytesSync([1, 2, 3]);

      unawaited(
        c
            .read(pendingShareProvider.notifier)
            .send(
              SharedContent(
                text: 'shared words',
                items: [
                  SharedItem(
                    path: '${dir.path}/p.png',
                    name: 'p.png',
                    isVideo: false,
                  ),
                ],
              ),
              chatIds: ['c1', 'c2'],
              personIds: const [],
              caption: '',
            ),
      );

      await hop(t);
      await hop(t);
      await hop(t);

      expect(
        intake.photosRead,
        greaterThan(0),
        reason: 'setup: the first photo upload began',
      );

      var rows = <QueuedRecord>[];
      unawaited(store!.load('u1').then((r) => rows = r));

      await hop(t);
      expect(
        rows.map((r) => (r.conversationId, r.body)),
        containsAll([('c1', 'shared words'), ('c2', 'shared words')]),
      );

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 2));
      await hop(t);
    },
  );
}

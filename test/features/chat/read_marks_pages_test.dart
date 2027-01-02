// Tests for read marks when a page covers the chat and must leave within 3 seconds.
import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/chat/presentation/photo_viewer.dart';
import 'package:sis/features/chat/presentation/profile_pages.dart';

import '../../support/offline_app.dart' show hop, listStored, startApp;
import '../../support/offline_net.dart' show Net;
import 'read_above_rig.dart';

class GroupReadChat extends ReadChat {
  GroupReadChat(super.net, super.server);
  @override
  Future<Result<List<Conversation>>> conversations() async {
    final last = server.rows.last;
    return Ok([
      Conversation(
        id: 'c1',
        title: 'Club',
        lastMessage: last.body,
        lastMessageAt: last.createdAt,
        lastSenderId: last.senderId,
        unread: server.unread,
      ),
    ]);
  }
}

Future<void> inGroup(WidgetTester t) async {
  await startApp(
    t,
    net: Net(),
    dir: dir,
    key: key,
    rows: const [],
    history: const [],
    chatOf: (net) => chat = GroupReadChat(net, server),
  );
  t.view.physicalSize = const Size(800, 1200);
  await listStored(t);
  chat.confirmAllSubscription();
  await hop(t);
  await openByTap(t);
  expect(server.unread, 0);
}

Future<void> covered(WidgetTester t, Future<void> Function() open) async {
  await open();
  final told = server.told;
  await deliverLiveMessage(t, 'under page');
  await within3s(t);
  expect(server.told, told, reason: 'read while nobody saw it');
  expect(server.unread, 1);
  await back(t);
  await within3s(t);
  expect(server.unread, 0);
  expect(server.told, greaterThan(told));
  await endApp(t);
}

Future<void> inChat(WidgetTester t) async {
  await runApp(t);
  await openByTap(t);
  expect(server.unread, 0, reason: 'fixture: all read');
}

Future<void> openAttachSheet(WidgetTester t) async {
  await t.tap(byKey('composer-attach'));
  await hop(t);
  expect(byKey('attach-photo'), findsOneWidget);
}

Future<Message> deliverLiveMessage(WidgetTester t, String body) async {
  final m = Message(
    id: 'c1-new-${server.rows.length}',
    conversationId: 'c1',
    senderId: 'u2',
    body: body,
    createdAt: DateTime.now().toUtc(),
  );
  chat.deliver(m);
  await hop(t);
  expect(
    server.rows.where((r) => r.id == m.id),
    hasLength(1),
    reason: 'fixture: on the server once',
  );
  return m;
}

Future<void> within3s(WidgetTester t) async {
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 100));
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await hop(t);
  expect(find.byType(MessageScreen), findsOneWidget);
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  testWidgets(
    'photo viewer over the open chat: no read mark while it covers, one within 3 s after it closes',
    (t) async {
      await inChat(t);
      await covered(t, () async {
        unawaited(
          openPhotoViewer(t.element(find.byType(MessageScreen)), const [
            'c1/1.png',
          ], 0),
        );
        await hop(t);
        expect(find.byType(PhotoViewer), findsOneWidget);
      });
    },
  );

  testWidgets(
    'group page over the open chat: no read mark while it covers, one within 3 s after it closes',
    (t) async {
      await inGroup(t);
      await covered(t, () async {
        await t.tap(byKey('conversation-title'));
        await hop(t);
        expect(find.byType(GroupScreen), findsOneWidget);
      });
    },
  );

  testWidgets(
    'a sheet that leaves the chat visible: a live message is read while the sheet is up',
    (t) async {
      await inChat(t);
      await openAttachSheet(t);
      final told = server.told;
      await deliverLiveMessage(t, 'under sheet');
      await within3s(t);
      expect(byKey('attach-photo'), findsOneWidget);
      expect(server.told, greaterThan(told));
      expect(server.unread, 0);
      await endApp(t);
    },
  );
}

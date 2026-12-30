// Tests for read marks when a page covers the chat and must leave within 3 seconds.
import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/chat_repository.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart' show ChangeCursor;
import 'package:sis/features/chat/presentation/profile_pages.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/offline_app.dart' show hop, listStored, startApp, endApp;
import '../../support/offline_net.dart' show Net;
import 'read_above_rig.dart';

class FeedChat extends ReadChat {
  FeedChat(super.net, super.server);
  final missed = <Message>[];
  @override
  Future<Result<ChangeCursor?>> newestChange() async =>
      Ok(ChangeCursor(DateTime.utc(2020), 'seed'));
  @override
  Future<Result<ChangePage>> changesSince(
    ChangeCursor cursor, {
    int limit = 500,
  }) async {
    final rows = [
      for (final m in missed)
        if (m.createdAt.isAfter(cursor.updatedAt)) m,
    ];
    return Ok(
      ChangePage(
        rows,
        rows.isEmpty ? null : ChangeCursor(rows.last.createdAt, rows.last.id),
      ),
    );
  }
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  late int told;

  /// Open the chat at the bottom and mark all messages as read.
  Future<void> inChat(WidgetTester t) async {
    await runApp(t);
    await openByTap(t);
    expect(server.unread, 0, reason: 'fixture: all read');
    told = server.told;
  }

  /// Helper to open the person page over the chat.
  Future<void> openPersonPage(WidgetTester t) async {
    await t.tap(byKey('conversation-title'));
    await hop(t);
    expect(find.byType(PersonScreen), findsOneWidget);
  }

  /// Helper to open the attach sheet over the chat.
  Future<void> openAttachSheet(WidgetTester t) async {
    await t.tap(byKey('composer-attach'));
    await hop(t);
    expect(byKey('attach-photo'), findsOneWidget);
  }

  /// Deliver a live message while the chat is covered.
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

  /// Wait up to 3 seconds without any interaction.
  Future<void> within3s(WidgetTester t) async {
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
  }

  /// Return to the chat screen without closing it.
  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await hop(t);
    expect(find.byType(MessageScreen), findsOneWidget);
  }

  /// Helper that starts the app and re-joins the chat after a missed message.
  Future<StreamController<void>> inChatWithRejoin(WidgetTester t) async {
    final rejoined = StreamController<void>.broadcast();
    addTearDown(rejoined.close);
    await startApp(
      t,
      net: Net(),
      dir: dir,
      key: key,
      rows: const [],
      history: const [],
      chatOf: (net) => chat = FeedChat(net, server),
      rejoined: rejoined.stream,
    );
    t.view.physicalSize = const Size(800, 1200);
    await listStored(t);
    chat.confirmAllSubscription();
    await hop(t);
    await openByTap(t);
    expect(server.unread, 0, reason: 'fixture: all read');
    return rejoined;
  }

  /// Helper that puts a message on the server while the phone could not hear it,
  /// then lets the app catch up.
  Future<void> missedThenCaughtUp(
    WidgetTester t,
    StreamController<void> rejoined,
  ) async {
    final m = Message(
      id: 'c1-missed',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'missed',
      createdAt: DateTime.now().toUtc(),
    );
    server.rows.add(m);
    (chat as FeedChat).missed.add(m);
    rejoined.add(null);
    for (var i = 0; i < 5; i++) {
      await hop(t);
    }
    expect(
      loaded(t),
      contains('c1-missed'),
      reason: 'fixture: the catch-up brought it',
    );
  }

  testWidgets(
    'control: at the bottom and in front, a live message is read at once',
    (t) async {
      await inChat(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await within3s(t);
      expect(server.told, greaterThan(toldBefore));
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  testWidgets(
    'person page over the chat: the sender is not told read while it covers',
    (t) async {
      await inChat(t);
      await openPersonPage(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await within3s(t);
      expect(server.told, toldBefore, reason: 'read while nobody saw it');
      expect(server.unread, 1);
      await endApp(t);
    },
  );

  testWidgets(
    'person page closed: a message that arrived under it is read within 3 s',
    (t) async {
      await inChat(t);
      await openPersonPage(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await back(t);
      await within3s(t);
      expect(server.unread, 0, reason: 'still unread after the page closed');
      expect(server.told, greaterThan(toldBefore));
      await endApp(t);
    },
  );

  testWidgets(
    'attach sheet closed: a message that arrived under it is read within 3 s',
    (t) async {
      await inChat(t);
      await openAttachSheet(t);
      final toldBefore = server.told;
      await deliverLiveMessage(t, 'under page');
      await back(t);
      await within3s(t);
      expect(server.unread, 0, reason: 'still unread after the sheet closed');
      expect(server.told, greaterThan(toldBefore));
      await endApp(t);
    },
  );

  testWidgets(
    'control: at the bottom and in front, a message brought by the catch-up is read',
    (t) async {
      final r = await inChatWithRejoin(t);
      await missedThenCaughtUp(t, r);
      await within3s(t);
      expect(server.unread, 0);
      await endApp(t);
    },
  );

  testWidgets(
    'person page closed: a message the catch-up brought under it is read within 3 s',
    (t) async {
      final r = await inChatWithRejoin(t);
      await openPersonPage(t);
      await missedThenCaughtUp(t, r);
      await back(t);
      await within3s(t);
      expect(server.unread, 0, reason: 'still unread after the page closed');
      await endApp(t);
    },
  );
}

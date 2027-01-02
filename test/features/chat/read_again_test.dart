import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/presentation/profile_pages.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';

import '../../support/offline_app.dart' show hop, listStored, startApp, until;
import '../../support/offline_net.dart' show Net;
import '../../support/mark_fakes.dart' show MarkFake;
import 'read_above_rig.dart';
import 'read_marks_covered_test.dart' show FeedChat;

/// The on-phone store the app uses now.
DriftMessageStore storeOf(WidgetTester t) =>
    app(t).read(messageStoreProvider) as DriftMessageStore;

/// [endApp], then waits (bounded) until the store work the test started is
/// done, so no retry timer of the store is left over. [earlier] is the store of
/// a member who was signed in before.
Future<void> endClean(WidgetTester t, [DriftMessageStore? earlier]) async {
  final stores = [?earlier, storeOf(t)];
  await endApp(t);
  for (final s in stores) {
    var closed = false;
    unawaited(s.close().then((_) => closed = true));
    await until(t, 'the store closed', () async => closed);
  }
}

class Again extends FeedChat {
  Again(super.net, super.server);
  int asks = 0;
  @override
  Future<Result<void>> markRead(String id) {
    asks++;
    return super.markRead(id);
  }
}

late Again phone;

Future<void> start(WidgetTester t) async {
  final rejoined = StreamController<void>.broadcast();
  addTearDown(rejoined.close);
  await startApp(
    t,
    net: Net(),
    dir: dir,
    key: key,
    rows: const [],
    history: const [],
    chatOf: (net) => chat = phone = Again(net, server),
    rejoined: rejoined.stream,
    extra: [chatMarkRepositoryProvider.overrideWithValue(MarkFake())],
  );
  t.view.physicalSize = const Size(800, 1200);
  await listStored(t);
  chat.confirmAllSubscription();
  await hop(t);
  await openByTap(t);
  expect(server.unread, 0);
}

Future<void> wait(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await t.pump(const Duration(seconds: 1));
    for (var j = 0; j < 8; j++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }
}

Future<void> liveFails(WidgetTester t) async {
  phone.failMarks = 1000;
  chat.deliver(
    Message(
      id: 'c1-new-1',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'live',
      createdAt: DateTime.now().toUtc(),
    ),
  );
  await hop(t);
  await wait(t, 2);
  expect(phone.lostMarks, greaterThan(0));
  expect(server.unread, 1);
  final n = phone.lostMarks;
  await wait(t, 20);
  expect(
    phone.lostMarks,
    greaterThan(n),
    reason: 'control: the clock sends it again',
  );
}

Future<void> openPersonPage(WidgetTester t) async {
  await t.tap(byKey('conversation-title'));
  await hop(t);
  expect(find.byType(PersonScreen), findsOneWidget);
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await hop(t);
  expect(find.byType(MessageScreen), findsOneWidget);
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);
  for (final where in [
    'scrolled up',
    'person page over the chat',
    'SIS behind',
  ]) {
    testWidgets(
      '$where: a failed mark is not sent while nobody sees the chat, then once',
      (WidgetTester t) async {
        await start(t);
        await liveFails(t);
        if (where == 'scrolled up') await readUp(t);
        if (where == 'person page over the chat') await openPersonPage(t);
        if (where == 'SIS behind') {
          await lifecycle(t, const [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]);
        }

        phone.failMarks = 0;
        final told = server.told;
        final asks = phone.asks;
        await wait(t, 40);
        expect(phone.asks, asks);
        expect(server.told, told);

        if (where == 'scrolled up') await goDown(t);
        if (where == 'person page over the chat') await back(t);
        if (where == 'SIS behind') {
          await lifecycle(t, const [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]);
        }

        await wait(t, 40);
        expect(server.told, told + 1);
        expect(server.unread, 0);
        await endClean(t);
      },
    );
  }
}

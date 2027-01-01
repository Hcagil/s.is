import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/chat/presentation/profile_pages.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show chatMarkRepositoryProvider, conversationListProvider;

import '../../support/offline_app.dart' show hop, listStored, startApp;
import '../../support/offline_net.dart' show Net;
import '../../support/mark_fakes.dart' show MarkFake;
import 'read_above_rig.dart';
import 'read_marks_tap_test.dart'
    show TwoChat, two, start, background, state, forA, tapB, chatB, expectBOpen;

class MarkedChat extends TwoChat {
  MarkedChat(super.net, super.server, this.mark);
  final MarkFake mark;

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final r = await super.conversations();
    if (r is! Ok<List<Conversation>>) return r;
    return Ok([
      for (final c in r.value)
        c.id == 'c1' && mark.calls.contains('c1')
            ? Conversation(
                id: c.id,
                other: c.other,
                lastMessage: c.lastMessage,
                lastMessageAt: c.lastMessageAt,
                lastSenderId: c.lastSenderId,
                unread: c.unread,
                markedUnread: true,
              )
            : c,
    ]);
  }
}

Future<void> resume(WidgetTester t) async {
  state(t, AppLifecycleState.hidden);
  state(t, AppLifecycleState.inactive);
  state(t, AppLifecycleState.resumed);
}

Future<void> hops(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await hop(t);
  }
}

Future<void> pageBack(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await hop(t);
  await hop(t);
}

bool markedA(WidgetTester t) =>
    app(t)
        .read(conversationListProvider)
        .value!
        .firstWhere((c) => c.id == 'c1')
        .markedUnread;

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  testWidgets('a mark made offline is sent later, once', (t) async {
    await start(t, false);
    await background(t);
    forA();
    await hop(t);
    final told = server.told;
    chat.net.up = false;
    await resume(t);
    await hops(t);
    expect(server.unread, 1);
    chat.net.up = true;
    await background(t);
    await resume(t);
    await hops(t);
    expect(server.unread, 0);
    expect(server.told, told + 1);
    await endApp(t);
  });

  testWidgets(
    'closed by a tap earlier, then opened and closed by back: A is still marked',
    (t) async {
      await start(t, false);
      tapB(t);
      await hops(t);
      expectBOpen(t, 'b old');
      await pageBack(t);
      expect(find.byType(MessageScreen), findsNothing);
      await openByTap(t);
      forA();
      await hop(t);
      two.ids.clear();
      await pageBack(t);
      expect(two.ids, contains('c1'));
      await endApp(t);
    },
  );

  testWidgets(
    'A marked as unread stays unread after a page closes over chat B',
    (t) async {
      final mark = MarkFake();
      await startApp(
        t,
        net: Net(),
        dir: dir,
        key: key,
        rows: const [],
        history: const [],
        chatOf: (net) => chat = two = MarkedChat(net, server, mark),
        extra: [chatMarkRepositoryProvider.overrideWithValue(mark)],
      );
      t.view.physicalSize = const Size(800, 1200);
      await listStored(t);
      chat.confirmAllSubscription();
      await hop(t);

      await t.longPress(byKey('conversation-c1'));
      await hop(t);
      await t.tap(byKey('chat-menu-select'));
      await hop(t);
      await t.tap(byKey('selection-more'));
      await hop(t);
      await t.tap(byKey('selection-unread'));
      await hop(t);
      expect(mark.calls, ['c1']);
      expect(markedA(t), isTrue);
      two.ids.clear();
      await t.tap(byKey('conversation-$chatB'));
      await hops(t);
      expect(find.byType(MessageScreen), findsOneWidget);
      await t.tap(byKey('conversation-title'));
      await hop(t);
      expect(find.byType(PersonScreen), findsOneWidget);
      await pageBack(t);
      await hops(t);
      await pageBack(t);
      expect(find.byType(MessageScreen), findsNothing);
      expect(two.ids, isNot(contains('c1')));
      expect(markedA(t), isTrue);
      await endApp(t);
    },
  );
}

import 'dart:async';

import 'package:flutter/material.dart' hide runApp;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/presentation/message_screen.dart';
import 'package:sis/features/notifications/application/push_controller.dart'
    show pushSourceProvider;

import '../../support/fakes.dart' show PushSourceFake;
import '../../support/offline_app.dart' show hop, startApp, listStored;
import '../../support/offline_net.dart' show Net;
import 'read_above_rig.dart';

/// The app opens a tapped notification only for an id of the server's form.
const chatB = '00000000-0000-4000-8000-0000000000c2';

class TwoChat extends ReadChat {
  TwoChat(super.net, super.server) {
    history[chatB] = [
      _msg('c2-0', chatB, 'u3', 'b old', const Duration(hours: 1)),
    ];
  }

  int c2Read = 1;
  final ids = <String>[];

  /// B's rows the server counts as unread: what the sender sees as not read.
  int get unreadB => history[chatB]!.length - c2Read;

  /// While set, the server's answer to a read of B waits for it.
  Completer<void>? holdB;

  /// Whether a held answer holds what came while it was on its way.
  bool newInAnswer = true;
  int readsOfB = 0;

  @override
  Future<Result<List<Message>>> messages(String conversationId) async {
    if (conversationId != chatB) return super.messages(conversationId);
    readsOfB++;
    final hold = holdB;
    if (hold == null || hold.isCompleted) return super.messages(conversationId);
    final before = [...history[chatB]!];
    await hold.future;
    return newInAnswer ? super.messages(conversationId) : Ok(before);
  }

  @override
  Future<Result<void>> markRead(String conversationId) async {
    ids.add(conversationId);
    if (conversationId == chatB) {
      c2Read = history[chatB]!.length;
      return const Ok(null);
    }
    return super.markRead(conversationId);
  }

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final r = await super.conversations();
    if (r is! Ok<List<Conversation>>) return r;
    final last = history[chatB]!.last;
    return Ok([
      ...r.value,
      Conversation(
        id: chatB,
        other: const Member(userId: 'u3', displayName: 'Cy'),
        lastMessage: last.body,
        lastMessageAt: last.createdAt,
        lastSenderId: last.senderId,
        unread: history[chatB]!.length - c2Read,
      ),
    ]);
  }
}

Message _msg(
  String id,
  String conv,
  String from,
  String body, [
  Duration ago = Duration.zero,
]) => Message(
  id: id,
  conversationId: conv,
  senderId: from,
  body: body,
  createdAt: DateTime.now().toUtc().subtract(ago),
);

late TwoChat two;
Future<void> start(
  WidgetTester t,
  bool scrolled, {
  List<Override> extra = const [],
}) async {
  await startApp(
    t,
    net: Net(),
    dir: dir,
    key: key,
    rows: const [],
    history: const [],
    chatOf: (net) => chat = two = TwoChat(net, server),
    extra: extra,
  );
  t.view.physicalSize = const Size(800, 1200);
  await listStored(t);
  chat.confirmAllSubscription();
  await hop(t);
  await openByTap(t);
  // He has been in A for a while: the phone's store is done writing A.
  for (var i = 0; i < 6; i++) {
    await hop(t);
  }
  if (scrolled) await readUp(t);
  two.ids.clear();
}

Future<void> background(WidgetTester t) async {
  for (final s in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    t.binding.handleAppLifecycleStateChanged(s);
    await t.pump();
  }
  await hop(t);
}

void state(WidgetTester t, AppLifecycleState s) =>
    t.binding.handleAppLifecycleStateChanged(s);

void forA() => chat.deliver(_msg('c1-away', 'c1', 'u2', 'for a'));
void forB() => chat.deliver(_msg('c2-away', chatB, 'u3', 'for b'));

void tapB(WidgetTester t) =>
    (app(t).read(pushSourceProvider) as PushSourceFake).openConversation(chatB);

/// Chat B's own screen is open; the list row shows the same texts.
void expectBOpen(WidgetTester t, String text) {
  expect(loaded(t), contains('c2-0'), reason: 'fixture: B has its history');
  expect(
    find.descendant(of: find.byType(MessageScreen), matching: find.text(text)),
    findsWidgets,
    reason: 'fixture: chat B is on top',
  );
}

void main() {
  setUp(setUpPhone);
  tearDown(tearDownPhone);

  for (final scrolled in [true, false]) {
    for (final resumeFirst in [true, false]) {
      for (final when in ['before', 'during', 'after']) {
        testWidgets('${scrolled ? "scrolled up" : "at the bottom"}, '
            '${resumeFirst ? "resume then tap" : "tap then resume"}, '
            'messages $when the resume', (t) async {
          await start(t, scrolled);
          await background(t);

          if (when == 'before') {
            forA();
            forB();
            await hop(t);
            expect(
              two.ids,
              isNot(contains('c1')),
              reason: 'marked read while still in the background',
            );
          }

          void resume() {
            state(t, AppLifecycleState.hidden);
            state(t, AppLifecycleState.inactive);
            if (when == 'during') {
              forA();
              forB();
            }
            state(t, AppLifecycleState.resumed);
          }

          if (resumeFirst) {
            resume();
            tapB(t);
          } else {
            tapB(t);
            resume();
          }

          if (when == 'after') {
            await hop(t);
            two.ids.clear();
            forA();
            forB();
          }

          for (var i = 0; i < 3; i++) {
            await hop(t);
          }

          expectBOpen(t, 'for b');

          await t.binding.handlePopRoute();
          await hop(t);
          await hop(t);

          expect(
            find.byType(MessageScreen),
            findsNothing,
            reason: 'fixture: back on the list',
          );

          expect(
            two.ids,
            isNot(contains('c1')),
            reason: 'markRead(A) was sent: ${two.ids}',
          );
          expect(number(t), 1, reason: 'A keeps its unread number');

          await endApp(t);
        });
      }
    }
  }

  testWidgets(
    'no tap: scrolled up, message while in background, back: still unread',
    (t) async {
      await start(t, true);
      await background(t);
      forA();
      await hop(t);
      state(t, AppLifecycleState.hidden);
      state(t, AppLifecycleState.inactive);
      state(t, AppLifecycleState.resumed);
      for (var i = 0; i < 3; i++) {
        await hop(t);
      }
      expect(two.ids, isNot(contains('c1')));
      expect(server.unread, 1);
      await endApp(t);
    },
  );

  testWidgets('no tap: scrolled up, message during the resume: still unread', (
    t,
  ) async {
    await start(t, true);
    await background(t);
    state(t, AppLifecycleState.hidden);
    state(t, AppLifecycleState.inactive);
    forA();
    state(t, AppLifecycleState.resumed);
    for (var i = 0; i < 3; i++) {
      await hop(t);
    }
    expect(two.ids, isNot(contains('c1')));
    expect(server.unread, 1);
    await endApp(t);
  });

  for (final tap in [true, false]) {
    testWidgets(
      'phone order: the message is only on the server while away, ${tap ? "tap" : "no tap"}: A stays unread',
      (t) async {
        await start(t, true);
        await background(t);
        server.rows.add(_msg('c1-server', 'c1', 'u2', 'only on server'));
        state(t, AppLifecycleState.hidden);
        state(t, AppLifecycleState.inactive);
        state(t, AppLifecycleState.resumed);
        if (tap) {
          tapB(t);
        }
        for (var i = 0; i < 3; i++) {
          await hop(t);
        }
        expect(
          two.ids,
          isNot(contains('c1')),
          reason: 'markRead(A) was sent: ${two.ids}',
        );
        expect(server.unread, 1);
        await endApp(t);
      },
    );
  }
}

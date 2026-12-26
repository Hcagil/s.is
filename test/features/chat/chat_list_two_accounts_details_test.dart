import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart'
    show chatPinRepositoryProvider;
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/group_member.dart';
import 'package:sis/features/chat/domain/group_settings.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/chat_card_pump.dart' show conv, pumpCardList;
import '../../support/fakes.dart';
import '../../support/pin_fakes.dart';
import 'chat_list_failed_refresh_test.dart' show frames;
import 'chat_list_two_accounts_test.dart'
    show SlowChat, appOf, bora, boras, signsIn;
import 'profile_pages_test.dart'
    show
        World,
        bob,
        byKey,
        cem,
        clubPage,
        containerOf,
        me,
        openChat,
        pumpApp,
        settle,
        tapKey,
        withBob;

/// The server stores the next message only when [stored] completes.
class LateSend extends SlowChat {
  final stored = Completer<void>();

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    await stored.future;
    sent.add((conversationId: conversationId, body: body, replyTo: replyTo));
    return Ok(
      Message(
        id: id,
        conversationId: conversationId,
        senderId: 'u1',
        body: body,
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }
}

Future<void> boraIn(
  WidgetTester t,
  ProviderContainer c,
  World w,
  List<Conversation> list,
) async {
  final auth = c.read(authRepositoryProvider) as FakeAuth;
  final out = auth.signOut();
  await frames(t);
  await out;
  expect(byKey('conversation-c1'), findsNothing, reason: 'signed out');
  w.chat.conversationsResult = Ok(list);
  auth.member = bora;
  final back = auth.signInWithGoogle();
  await frames(t);
  await back;
  expect(c.read(currentUserIdProvider), 'u9');
  expect(byKey('conversation-c1'), findsOneWidget, reason: 'her list');
}

void main() {
  testWidgets(
    'a pinned message of the old account, refused late, leaves the pinned message of the new one',
    (t) async {
      final pins = ChatPinFake()
        ..hold = Completer<void>()
        ..writeResult = const Err(DeniedFailure());
      final w = World(
        self: 'u1',
        extra: [chatPinRepositoryProvider.overrideWithValue(pins)],
      );
      await pumpApp(t, w);
      final c = containerOf(t);
      await openChat(t, 'c1');
      await t.longPress(byKey('message-t1'));
      await settle(t);
      await t.tap(byKey('menu-pin'));
      await t.pump(const Duration(milliseconds: 100));
      expect(pins.calls, contains('message:c1:t1'));
      await boraIn(t, c, w, [withBob.withPinnedMessage('l2')]);
      pins.messages['l2'] = w.chat.history['c1']!.firstWhere(
        (m) => m.id == 'l2',
      );
      pins.hold!.complete();
      await frames(t);
      await openChat(t, 'c1');
      await frames(t);
      expect(
        byKey('pinned-bar'),
        findsOneWidget,
        reason: 'her own pinned message',
      );
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'who may pin, changed by the old account and refused late, stays as it is for the new one',
    (t) async {
      final pins = ChatPinFake()
        ..hold = Completer<void>()
        ..writeResult = const Err(DeniedFailure());
      final w = World(
        self: 'u1',
        extra: [chatPinRepositoryProvider.overrideWithValue(pins)],
      );
      w.chat.groupRosters['g1'] = [
        const GroupMember(member: me, isAdmin: true),
        const GroupMember(member: bob, isAdmin: false, colorSlot: 1),
        const GroupMember(member: cem, isAdmin: false, colorSlot: 2),
      ];
      await clubPage(t, w);
      final c = containerOf(t);
      await tapKey(t, 'setting-membersCanPin');
      await tapKey(t, 'menu-pin-admins');
      expect(pins.calls, contains('who:g1:false'));
      w.chat.groupRosters['g1'] = [
        const GroupMember(member: bora, isAdmin: false),
        const GroupMember(member: bob, isAdmin: true, colorSlot: 1),
        const GroupMember(member: cem, isAdmin: false, colorSlot: 2),
      ];
      await boraIn(t, c, w, [
        withBob,
        const Conversation(
          id: 'g1',
          title: 'Club',
          lastMessage: 'yo',
          settings: GroupSettings(membersCanPin: false),
        ),
      ]);
      pins.hold!.complete();
      await frames(t);
      await openChat(t, 'g1');
      await t.longPress(byKey('message-gt'));
      await settle(t);
      expect(byKey('menu-reply'), findsOneWidget, reason: 'the menu is open');
      expect(byKey('menu-pin'), findsNothing, reason: 'only admins may pin');
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 3));
    },
  );

  testWidgets(
    'a message of the old account stored late does not show in the list of the new one',
    (t) async {
      final chat = LateSend()
        ..conversationsResult = Ok<List<Conversation>>([
          conv('c1', bob, 1),
          conv('c2', cem, 2),
        ]);
      addTearDown(chat.answerAll);
      await pumpCardList(t, chat: chat);
      final c = appOf(t);
      await t.tap(byKey('conversation-c1'));
      await frames(t);
      await t.enterText(byKey('composer-field'), 'from maya');
      await frames(t);
      await t.tap(byKey('composer-send'));
      await frames(t);
      expect(
        find.textContaining('from maya', findRichText: true),
        findsWidgets,
        reason: 'shown to maya at once',
      );
      await signsIn(t, c, chat, [boras('c1', bob, 1), boras('c2', cem, 2)]);
      chat.stored.complete();
      await frames(t);
      expect(chat.sent, isNotEmpty, reason: 'it was stored now');
      expect(
        find.textContaining('from maya', findRichText: true),
        findsNothing,
      );
      expect(
        find.textContaining('bora c1', findRichText: true),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );
}

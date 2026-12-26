import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/archive_fakes.dart';
import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';
import '../../support/mark_fakes.dart';
import '../../support/pin_fakes.dart';
import 'chat_list_change_during_refresh_test.dart' show PinServer;
import 'chat_list_failed_refresh_test.dart' show frames, heldRefresh;

/// Opens a chat card, taps a menu item and waits for the UI to settle.
Future<void> tapMenu(WidgetTester t, String id, String item) async {
  await openCard(t, id);
  await t.tap(byKey('chat-menu-$item'));
  await frames(t);
}

/// Releases the held refresh, waits for the answer to land and settles.
Future<void> land(WidgetTester t, ChatFake chat, Future<void> done) async {
  chat.releaseList();
  await frames(t);
  await done;
  await frames(t);
}

/// Returns true if conversation `a` is visually above `b`.
bool above(WidgetTester t, String a, String b) {
  return t.getTopLeft(byKey('conversation-$a')).dy <
      t.getTopLeft(byKey('conversation-$b')).dy;
}

/// Creates a live message with the current UTC time.
Message live(String id, String chat, String body, String sender) {
  return Message(
    id: id,
    conversationId: chat,
    senderId: sender,
    body: body,
    createdAt: DateTime.now().toUtc(),
  );
}

void main() {
  late ChatFake chat;

  setUp(() {
    chat = ChatFake(self: 'u1')
      ..conversationsResult = Ok([
        conv('c1', bob, 1),
        conv('c2', cem, 2, unread: 2),
      ]);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'several changes on one chat during one slow refresh stay when ${fails ? 'the refresh fails' : 'the older answer lands'}',
      (WidgetTester t) async {
        await pumpCardList(t, chat: chat, pins: PinServer(chat));
        final Result<List<Conversation>> answer = fails
            ? const Err(NetworkFailure('offline', retryable: true))
            : chat.conversationsResult;
        final h = await heldRefresh(t, chat, answer);
        chat.deliver(live('m1', 'c2', 'fresh words', cem.userId));
        await frames(t);
        await tapMenu(t, 'c2', 'unread');
        await tapMenu(t, 'c2', 'pin');
        chat.deliver(live('m2', 'c1', 'newer words', bob.userId));
        await frames(t);
        void check(String when) {
          expect(
            find.textContaining('fresh words', findRichText: true),
            findsOneWidget,
            reason: when,
          );
          expect(byKey('unread-c2'), findsNothing, reason: when);
          expect(above(t, 'c2', 'c1'), isTrue, reason: when);
          expect(
            find.textContaining('newer words', findRichText: true),
            findsOneWidget,
            reason: when,
          );
        }

        check('before');
        await land(t, chat, h.done);
        check('after');
      },
    );
  }

  testWidgets(
    'pinned and unpinned again during one slow refresh: the last change counts',
    (WidgetTester t) async {
      await pumpCardList(t, chat: chat, pins: PinServer(chat));
      final h = await heldRefresh(t, chat, chat.conversationsResult);
      await tapMenu(t, 'c2', 'pin');
      expect(above(t, 'c2', 'c1'), isTrue);
      await tapMenu(t, 'c2', 'pin');
      expect(above(t, 'c1', 'c2'), isTrue);
      await land(t, chat, h.done);
      expect(above(t, 'c1', 'c2'), isTrue);
    },
  );

  for (final kind in ['pin', 'archive', 'unread']) {
    for (final refusedFirst in [true, false]) {
      testWidgets(
        'the server refuses $kind ${refusedFirst ? 'before' : 'after'} the older answer lands',
        (WidgetTester t) async {
          final gate = Completer<void>();
          final refuse = const Err<void>(DeniedFailure());
          final pinFake = ChatPinFake()
            ..hold = gate
            ..writeResult = refuse;
          final archiveFake = ChatArchiveFake()
            ..hold = gate
            ..result = refuse;
          final markFake = MarkFake()
            ..hold()
            ..result = refuse;
          if (kind == 'unread') {
            chat.conversationsResult = Ok([
              conv('c1', bob, 1),
              conv('c2', cem, 2),
            ]);
          }
          await pumpCardList(
            t,
            chat: chat,
            pins: pinFake,
            archive: archiveFake,
            mark: markFake,
          );
          final h = await heldRefresh(t, chat, chat.conversationsResult);
          bool changed() {
            switch (kind) {
              case 'pin':
                return above(t, 'c2', 'c1');
              case 'archive':
                return byKey('conversation-c2').evaluate().isEmpty;
              case 'unread':
                return weight(t, byKey('conversation-c2')) >
                    weight(t, byKey('conversation-c1'));
              default:
                return false;
            }
          }

          expect(changed(), isFalse, reason: 'at the start');
          await tapMenu(t, 'c2', kind);
          expect(changed(), isTrue, reason: 'at once');

          void refuseNow() {
            gate.complete();
            markFake.release();
          }

          if (refusedFirst) {
            refuseNow();
            await frames(t);
            expect(changed(), isFalse, reason: 'refused');
            await land(t, chat, h.done);
            expect(changed(), isFalse, reason: 'after the answer');
          } else {
            await land(t, chat, h.done);
            expect(
              changed(),
              isTrue,
              reason: 'answer landed, server not yet answered',
            );
            refuseNow();
            await frames(t);
            expect(changed(), isFalse, reason: 'refused');
          }
          expect(byKey('conversation-c2'), findsOneWidget);
          expect(byKey('conversation-c1'), findsOneWidget);
          await t.pump(const Duration(seconds: 3));
        },
      );
    }
  }

  testWidgets(
    'a refused pin and a failed refresh together leave the chat unpinned',
    (WidgetTester t) async {
      final gate = Completer<void>();
      final pinFake = ChatPinFake()
        ..hold = gate
        ..writeResult = const Err<void>(DeniedFailure());
      await pumpCardList(t, chat: chat, pins: pinFake);
      final h = await heldRefresh(
        t,
        chat,
        const Err(NetworkFailure('offline', retryable: true)),
      );
      await tapMenu(t, 'c2', 'pin');
      expect(above(t, 'c2', 'c1'), isTrue);
      gate.complete();
      await frames(t);
      expect(above(t, 'c1', 'c2'), isTrue, reason: 'refused');
      await land(t, chat, h.done);
      expect(byKey('conversation-c2'), findsOneWidget);
      expect(above(t, 'c1', 'c2'), isTrue);
    },
  );

  testWidgets('a chat the answer no longer holds is not added back', (
    WidgetTester t,
  ) async {
    await pumpCardList(t, chat: chat, pins: PinServer(chat));
    final gone = Ok<List<Conversation>>([conv('c1', bob, 1)]);
    final h = await heldRefresh(t, chat, gone);
    chat.deliver(live('m1', 'c2', 'fresh words', cem.userId));
    await frames(t);
    await tapMenu(t, 'c2', 'unread');
    await tapMenu(t, 'c2', 'pin');
    expect(byKey('conversation-c2'), findsOneWidget);
    await land(t, chat, h.done);
    expect(byKey('conversation-c2'), findsNothing);
    expect(byKey('conversation-c1'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/archive_fakes.dart';
import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';
import '../../support/mark_fakes.dart';
import '../../support/pin_fakes.dart';
import 'chat_list_failed_refresh_test.dart' show frames;

const bora = Member(userId: 'u9', displayName: 'Bora');

/// The server as each account sees it: every list read answers what stood
/// there when it was asked, late if told so, and every account has its own
/// live stream.
class SlowChat extends ChatFake {
  bool holding = false;
  final reads = <Completer<void>>[];
  final joins = <StreamController<Message>>[];

  @override
  Future<Result<List<Conversation>>> conversations() async {
    final snapshot = conversationsResult;
    calls.add('conversations');
    final gate = holding ? Completer<void>() : null;
    if (gate != null) reads.add(gate);
    await Future<void>.delayed(Duration.zero);
    if (gate != null) await gate.future;
    return snapshot;
  }

  @override
  Future<Result<Stream<Message>>> incomingAll() async {
    final live = StreamController<Message>.broadcast();
    joins.add(live);
    await Future<void>.delayed(Duration.zero);
    return Ok(live.stream);
  }

  void answerAll() {
    for (final gate in reads) {
      if (!gate.isCompleted) gate.complete();
    }
  }
}

bool above(WidgetTester t, String a, String b) =>
    t.getTopLeft(byKey('conversation-$a')).dy <
    t.getTopLeft(byKey('conversation-$b')).dy;

ProviderContainer appOf(WidgetTester t) => ProviderScope.containerOf(
  t.element(byKey('conversation-c1')),
  listen: false,
);

Conversation boras(
  String id,
  Member other,
  int minute, {
  bool pinned = false,
  bool archived = false,
  bool marked = false,
  int unread = 0,
}) => Conversation(
  id: id,
  other: other,
  lastMessage: 'bora $id',
  lastMessageAt: DateTime.now().toUtc().subtract(Duration(minutes: minute)),
  lastSenderId: other.userId,
  unread: unread,
  markedUnread: marked,
  archived: archived,
  pinned: pinned,
);

/// Maya signs out and [who] signs in, with [list] on the server.
Future<void> signsIn(
  WidgetTester t,
  ProviderContainer c,
  SlowChat chat,
  List<Conversation> list, {
  bool firstReadHeld = false,
  Member who = bora,
}) async {
  final auth = c.read(authRepositoryProvider) as FakeAuth;
  final out = auth.signOut();
  await frames(t);
  await out;
  expect(byKey('conversation-c1'), findsNothing, reason: 'signed out');
  chat.conversationsResult = Ok(list);
  chat.holding = firstReadHeld;
  auth.member = who;
  final asked = chat.calls.where((x) => x == 'conversations').length;
  final back = auth.signInWithGoogle();
  await frames(t);
  await back;
  expect(c.read(currentUserIdProvider), who.userId);
  expect(
    chat.calls.where((x) => x == 'conversations').length,
    greaterThan(asked),
    reason: 'the new account asked for its list',
  );
  if (!firstReadHeld) {
    expect(byKey('conversation-c1'), findsOneWidget, reason: 'the new list');
  }
}

const refuse = Err<void>(DeniedFailure());

void main() {
  for (final kind in ['pin', 'archive', 'unread']) {
    for (final held in [false, true]) {
      testWidgets(
        '$kind of the old account refused ${held ? 'during' : 'after'} the first read of the new one',
        (t) async {
          // 1.
          final gate = Completer<void>();
          final pins = ChatPinFake()
            ..hold = gate
            ..writeResult = refuse;
          final archive = ChatArchiveFake()
            ..hold = gate
            ..result = refuse;
          final mark = MarkFake()
            ..hold()
            ..result = refuse;
          final chat = SlowChat()
            ..conversationsResult = Ok([
              conv('c1', bob, 1),
              conv('c2', cem, 2),
            ]);
          addTearDown(chat.answerAll);

          // 2.
          await pumpCardList(
            t,
            chat: chat,
            pins: pins,
            archive: archive,
            mark: mark,
          );
          final c = appOf(t);

          // 3.
          await openCard(t, 'c2');
          await t.tap(byKey('chat-menu-$kind'));
          await frames(t);

          // 4.
          expect(
            [...pins.calls, ...archive.calls, ...mark.calls],
            hasLength(1),
            reason: 'the server was asked',
          );

          // 5.
          void check(String when) {
            switch (kind) {
              case 'pin':
                expect(above(t, 'c2', 'c1'), isTrue, reason: when);
                break;
              case 'archive':
                expect(byKey('conversation-c1'), findsOneWidget, reason: when);
                expect(byKey('conversation-c2'), findsNothing, reason: when);
                break;
              case 'unread':
                expect(
                  weight(t, byKey('conversation-c2')),
                  greaterThan(weight(t, byKey('conversation-c1'))),
                  reason: when,
                );
                break;
            }
          }

          // 6.
          await signsIn(t, c, chat, [
            boras('c1', bob, 1),
            boras(
              'c2',
              cem,
              2,
              pinned: kind == 'pin',
              archived: kind == 'archive',
              marked: kind == 'unread',
            ),
          ], firstReadHeld: held);

          // 7.
          if (!held) check('before the refusal');

          // 8.
          gate.complete();
          mark.release();
          await frames(t);

          // 9.
          if (held) {
            chat.answerAll();
            await frames(t);
          }

          // 10.
          check('after the refusal');
          expect(t.takeException(), isNull);
        },
      );
    }
  }
}

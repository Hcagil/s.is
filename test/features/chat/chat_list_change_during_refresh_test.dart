import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import '../../support/archive_fakes.dart';
import '../../support/pin_fakes.dart';
import '../../support/chat_delete_fakes.dart';
import '../../support/chat_card_pump.dart';
import '../../support/fakes.dart';
import '../../support/mark_fakes.dart';

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 40; i++) {
    await t.pump(const Duration(milliseconds: 25));
  }
}

ChatFake two() => ChatFake()
  ..conversationsResult = Ok([
    conv('c1', bob, 1),
    conv('c2', cem, 2, unread: 2),
  ]);

void serverSet(
  ChatFake chat,
  String id, {
  bool? pinned,
  bool? archived,
  bool? marked,
}) {
  final rows = (chat.conversationsResult as Ok<List<Conversation>>).value;
  chat.conversationsResult = Ok<List<Conversation>>([
    for (final c in rows)
      if (c.id != id)
        c
      else
        Conversation(
          id: c.id,
          other: c.other,
          lastMessage: c.lastMessage,
          lastMessageAt: c.lastMessageAt,
          lastSenderId: c.lastSenderId,
          unread: c.unread,
          markedUnread: marked ?? c.markedUnread,
          pinned: pinned ?? c.pinned,
          archived: archived ?? c.archived,
        ),
  ]);
}

class PinServer extends ChatPinFake {
  PinServer(this.chat);
  final ChatFake chat;
  @override
  Future<Result<void>> setChatPinned(String conversationId, bool pinned) async {
    final r = await super.setChatPinned(conversationId, pinned);
    if (r is Ok) serverSet(chat, conversationId, pinned: pinned);
    return r;
  }
}

class ArchiveServer extends ChatArchiveFake {
  ArchiveServer(this.chat);
  final ChatFake chat;
  @override
  Future<Result<void>> setArchived(String conversationId, bool archived) async {
    final r = await super.setArchived(conversationId, archived);
    if (r is Ok) serverSet(chat, conversationId, archived: archived);
    return r;
  }
}

class MarkServer extends MarkFake {
  MarkServer(this.chat);
  final ChatFake chat;
  @override
  Future<Result<void>> markChatUnread(String conversationId) async {
    final r = await super.markChatUnread(conversationId);
    if (r is Ok) serverSet(chat, conversationId, marked: true);
    return r;
  }
}

Future<void> run(
  WidgetTester t, {
  required bool during,
  required ChatFake chat,
  required Future<void> Function() act,
  required void Function(String when) check,
  ChatArchiveFake? archive,
  ChatPinFake? pins,
  ChatDeleteFake? del,
  MarkFake? mark,
}) async {
  await pumpCardList(
    t,
    chat: chat,
    archive: archive,
    pins: pins,
    del: del,
    mark: mark,
  );
  final container = ProviderScope.containerOf(
    t.element(byKey('conversation-c1')),
    listen: false,
  );

  if (!during) {
    await act();
    await frames(t);
  }

  int reads() => chat.calls.where((c) => c == 'conversations').length;
  final n = reads();

  chat.holdList();
  addTearDown(chat.releaseList);

  final done = container.read(conversationListProvider.notifier).refresh();
  await frames(t);
  expect(reads(), greaterThan(n));

  if (during) {
    await act();
    await frames(t);
  }

  check('before the answer');
  chat.releaseList();
  await frames(t);
  await done;
  await frames(t);
  check('after the answer');
}

void main() {
  for (final during in [true, false]) {
    final suffix = during ? 'during the refresh' : 'before the refresh';

    testWidgets('open an unread chat $suffix', (t) async {
      final chat = two();
      await run(
        t,
        during: during,
        chat: chat,
        act: () async {
          await t.tap(byKey('conversation-c2'));
          await frames(t);
          await t.pageBack();
          await frames(t);
        },
        check: (when) {
          expect(byKey('unread-c2'), findsNothing, reason: when);
          expect(chat.markedRead, contains('c2'), reason: when);
        },
      );
    });

    testWidgets('mark as read from the card $suffix', (t) async {
      final chat = two();
      await run(
        t,
        during: during,
        chat: chat,
        act: () async {
          await t.longPress(byKey('conversation-c2'));
          await frames(t);
          await t.tap(byKey('chat-menu-unread'));
          await frames(t);
        },
        check: (when) {
          expect(byKey('unread-c2'), findsNothing, reason: when);
        },
      );
    });

    testWidgets('mark as unread from the card (c1 is read) $suffix', (t) async {
      final chat = ChatFake()
        ..conversationsResult = Ok([conv('c1', bob, 1), conv('c2', cem, 2)]);
      await run(
        t,
        during: during,
        chat: chat,
        act: () async {
          await t.longPress(byKey('conversation-c1'));
          await frames(t);
          await t.tap(byKey('chat-menu-unread'));
          await frames(t);
        },
        check: (when) {
          expect(
            weight(t, byKey('conversation-c1')),
            greaterThan(weight(t, byKey('conversation-c2'))),
            reason: when,
          );
        },
        mark: MarkServer(chat),
      );
    });

    testWidgets('pin from the card $suffix', (t) async {
      final chat = two();
      await run(
        t,
        during: during,
        chat: chat,
        pins: PinServer(chat),
        act: () async {
          await t.longPress(byKey('conversation-c2'));
          await frames(t);
          await t.tap(byKey('chat-menu-pin'));
          await frames(t);
        },
        check: (when) {
          expect(
            t.getTopLeft(byKey('conversation-c2')).dy,
            lessThan(t.getTopLeft(byKey('conversation-c1')).dy),
            reason: when,
          );
        },
      );
    });

    testWidgets('archive from the card $suffix', (t) async {
      final chat = two();
      await run(
        t,
        during: during,
        chat: chat,
        archive: ArchiveServer(chat),
        act: () async {
          await t.longPress(byKey('conversation-c2'));
          await frames(t);
          await t.tap(byKey('chat-menu-archive'));
          await frames(t);
        },
        check: (when) {
          expect(byKey('conversation-c2'), findsNothing, reason: when);
        },
      );
    });

    testWidgets('mute from the card $suffix', (t) async {
      final chat = two();
      await run(
        t,
        during: during,
        chat: chat,
        act: () async {
          await t.longPress(byKey('conversation-c2'));
          await frames(t);
          await t.tap(byKey('chat-menu-mute'));
          await frames(t);
          await t.tap(byKey('chat-mute-oneHour'));
          await frames(t);
        },
        check: (when) {
          expect(byKey('muted-c2'), findsOneWidget, reason: when);
        },
      );
    });

    testWidgets('delete from the card $suffix', (t) async {
      final chat = two();
      final del = ChatDeleteFake(chat: chat);
      await run(
        t,
        during: during,
        chat: chat,
        del: del,
        act: () async {
          await t.longPress(byKey('conversation-c2'));
          await frames(t);
          await t.tap(byKey('chat-menu-delete'));
          await frames(t);
          await t.tap(byKey('delete-chat-ok'));
          await frames(t);
          for (var i = 0; i < 7; i++) {
            await t.pump(const Duration(seconds: 1));
          }
          await frames(t);
        },
        check: (when) {
          expect(del.calls, ['hide:c2'], reason: when);
          expect(byKey('conversation-c2'), findsNothing, reason: when);
        },
      );
    });

    testWidgets(
      'delete still in its undo time when the answer arrives $suffix',
      (t) async {
        final chat = two();
        final del = ChatDeleteFake(chat: chat);
        await run(
          t,
          during: during,
          chat: chat,
          del: del,
          act: () async {
            await t.longPress(byKey('conversation-c2'));
            await frames(t);
            await t.tap(byKey('chat-menu-delete'));
            await frames(t);
            await t.tap(byKey('delete-chat-ok'));
            await frames(t);
          },
          check: (when) {
            expect(byKey('conversation-c2'), findsNothing, reason: when);
          },
        );
        for (var i = 0; i < 7; i++) {
          await t.pump(const Duration(seconds: 1));
        }
        await frames(t);
        expect(del.calls, ['hide:c2']);
        expect(byKey('conversation-c2'), findsNothing);
      },
    );
  }
}

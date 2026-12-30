@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/domain/session_state.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';

Future<void> startAgain(Phone p) async {
  p.chat.history['c1'] = [];
  p.chat.conversationsResult = const Ok([chatC1, chatG1]);
  await p.c.read(conversationListProvider.notifier).refresh();
  await quiet();
}

void main() {
  test(
    'F2 a jump answered after delete and restart brings nothing back',
    () async {
      final p = await startPhone();
      await p.openC1();
      final anchor = p.chat.history['c1']![10];
      final held = p.chat.holdAround();
      final asked = p.messages.jumpToAround(anchor);
      await until(
        'jump asked',
        () => p.chat.calls.any((c) => c.startsWith('around:c1:')),
      );
      await p.deleteC1();
      await startAgain(p);
      p.open('g1');
      await quiet();
      p.open('c1');
      await quiet();
      held.complete();
      await asked;
      await quiet();
      await quiet();

      expect(await p.leftovers('zebrafish'), {
        'screen': 0,
        'store': 0,
        'search': 0,
      }, reason: 'old messages came back after delete');
    },
  );

  test(
    'O1a a deleted chat opened again shows no old message while it loads',
    () async {
      final p = await startPhone();
      await p.openC1();
      p.open('g1');
      await quiet();
      await p.deleteC1();
      await startAgain(p);
      p.chat.holdMessages();
      p.open('c1');
      await quiet();
      expect(
        p.shown().where((b) => b.startsWith('zebrafish')),
        isEmpty,
        reason: 'old messages on screen while loading',
      );
      p.chat.releaseMessages();
    },
  );

  test(
    'O1b a deleted chat opened again offline shows no old message',
    () async {
      final p = await startPhone();
      await p.openC1();
      p.open('g1');
      await quiet();
      await p.deleteC1();
      await startAgain(p);
      p.chat.history.remove('c1');
      p.chat.messagesResult = const Err(
        NetworkFailure('offline', retryable: true),
      );
      p.open('c1');
      await quiet();
      await quiet();
      expect(
        p.shown().where((b) => b.startsWith('zebrafish')),
        isEmpty,
        reason: 'old messages on screen while loading offline',
      );
    },
  );

  test(
    'O1 control a chat that was not deleted opens at once with its messages',
    () async {
      final p = await startPhone();
      await p.openC1();
      p.open('g1');
      await quiet();
      p.chat.holdMessages();
      p.open('c1');
      await quiet();
      expect(p.shown(), isNotEmpty);
      expect(p.shown(), contains('zebrafish 119'));
      p.chat.releaseMessages();
    },
  );

  test(
    'O2 delete then the other person writes: only the new message remains',
    () async {
      final p = await startPhone();
      await p.openC1();
      p.open('g1');
      await quiet();
      p.chat.holdList();
      p.c.read(chatDeleteProvider.notifier).start([chatC1]);
      await until('server delete', () => p.del.calls.contains('hide:c1'));
      await quiet();
      p.chat.deliver(
        Message(
          id: 'n1',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'hello again',
          createdAt: DateTime.utc(2026, 2, 1),
        ),
      );
      await quiet();
      await quiet();

      expect(
        {
          'store': (await p.stored('c1'))
              .where((b) => b.startsWith('zebrafish'))
              .length,
          'search': (await p.found('zebrafish')).length,
        },
        {'store': 0, 'search': 0},
        reason: 'old messages kept after delete chat',
      );
      expect(await p.stored('c1'), [
        'hello again',
      ], reason: 'the new message only');
      p.chat.releaseList();
    },
  );

  test('O2 refusal a refused delete keeps everything', () async {
    final p = await startPhone();
    await p.openC1();
    p.open('g1');
    await quiet();
    p.del.hideResult = const Err(NetworkFailure('no', retryable: true));
    await p.deleteC1();
    expect(await p.stored('c1'), contains('zebrafish 119'));
    expect(await p.found('zebrafish'), isNotEmpty);
  });

  test('control sign out and sign in of the same member keeps the messages working', () async {
    final p = await startPhone();
    await p.openC1();
    final s = p.c.read(sessionControllerProvider.notifier) as Session;
    p.open('g1');
    await quiet();
    s.become(const SignedOut());
    await quiet();
    s.become(const Allowed(maya));
    await quiet();
    p.open('c1');
    await until('c1 again', () => p.shown().contains('zebrafish 119'));
  });
}

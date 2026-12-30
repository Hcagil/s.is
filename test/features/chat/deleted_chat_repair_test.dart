@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/group_member.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';

Future<void> startAgain(Phone p) async {
  p.chat.history['c1'] = [];
  p.chat.conversationsResult = const Ok([chatC1, chatG1]);
  await p.c.read(conversationListProvider.notifier).refresh();
  await quiet();
}

Message late(String id) => Message(
  id: id,
  conversationId: 'c1',
  senderId: 'u2',
  body: 'hello again',
  createdAt: DateTime.utc(2026, 2, 1),
);

void main() {
  test(
    'T1 F2: the old jump answer lands while the reopened chat is still reading',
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
      p.chat.holdMessages();
      p.open('c1');
      await quiet();
      held.complete();
      await asked;
      await quiet();
      p.chat.releaseMessages();
      await quiet();
      await quiet();
      expect(await p.leftovers('zebrafish'), {
        'screen': 0,
        'store': 0,
        'search': 0,
      });
    },
  );

  test('T2 O2: after the next chat list the new message stays and the old ones do not', () async {
    final p = await startPhone();
    await p.openC1();
    p.open('g1');
    await quiet();
    p.chat.holdList();
    p.c.read(chatDeleteProvider.notifier).start([chatC1]);
    await until('server delete', () => p.del.calls.contains('hide:c1'));
    await quiet();
    p.chat.deliver(late('n1'));
    await quiet();
    p.chat.conversationsResult = const Ok([chatC1, chatG1]);
    p.chat.releaseList();
    await p.c.read(conversationListProvider.notifier).refresh();
    await quiet();
    expect(await p.stored('c1'), ['hello again']);
    expect(await p.found('zebrafish'), isEmpty);
  });

  test('T3 O2: a message that lands while the delete request is out is not lost', () async {
    final p = await startPhone();
    await p.openC1();
    p.open('g1');
    await quiet();
    p.del.hold = Completer<void>();
    p.c.read(chatDeleteProvider.notifier).start([chatC1]);
    await until('server delete asked', () => p.del.calls.contains('hide:c1'));
    p.chat.deliver(late('n1'));
    await until(
      'new message stored',
      () async => (await p.stored('c1')).contains('hello again'),
    );
    p.del.hold!.complete();
    await quiet();
    await quiet();
    // ignore: avoid_print
    print(
      'T3 stored right after the delete: ${(await p.stored('c1')).length} rows, new one there: ${(await p.stored('c1')).contains('hello again')}',
    );
    // server
    p.chat.history['c1'] = [late('n1')];
    p.chat.conversationsResult = const Ok([chatC1, chatG1]);
    await p.c.read(conversationListProvider.notifier).refresh();
    await quiet();
    p.open('c1');
    await until(
      'the new message is back',
      () => p.shown().contains('hello again'),
    );
    await quiet();
    expect(await p.stored('c1'), ['hello again']);
    expect(await p.found('zebrafish'), isEmpty);
  });

  test(
    'T4 leaving and deleting a group erases it, the other chat stays',
    () async {
      final p = await startPhone();
      await p.openC1();
      p.open('g1');
      await until('g1 stored', () async => (await p.stored('g1')).length == 2);
      const g = chatG1;
      p.chat.groupRosters['g1'] = [
        const GroupMember(member: maya, isAdmin: false),
        const GroupMember(member: bora, isAdmin: true),
      ];
      p.chat.conversationsResult = Ok([chatC1, g]);
      await p.c.read(conversationListProvider.notifier).refresh();
      p.open('c1');
      await quiet();
      p.c.read(chatDeleteProvider.notifier).start([g]);
      await until('hidden', () => p.del.calls.contains('hide:g1'));
      await quiet();
      expect(await p.stored('g1'), isEmpty);
      expect(await p.found('hiker'), isEmpty);
      expect(await p.stored('c1'), contains('zebrafish 119'));
    },
  );

  test(
    'T5 deleting a group already left erases it, the other chat stays',
    () async {
      final p = await startPhone();
      await p.openC1();
      p.open('g1');
      await until('g1 stored', () async => (await p.stored('g1')).length == 2);
      final g = const Conversation(
        id: 'g1',
        title: 'Hikers',
        other: bora,
        hasLeft: true,
      );
      p.chat.groupRosters['g1'] = [
        const GroupMember(member: maya, isAdmin: false),
        const GroupMember(member: bora, isAdmin: true),
      ];
      p.chat.conversationsResult = Ok([chatC1, g]);
      await p.c.read(conversationListProvider.notifier).refresh();
      p.open('c1');
      await quiet();
      p.c.read(chatDeleteProvider.notifier).start([g]);
      await until('hidden', () => p.del.calls.contains('hide:g1'));
      await quiet();
      expect(await p.stored('g1'), isEmpty);
      expect(await p.found('hiker'), isEmpty);
      expect(await p.stored('c1'), contains('zebrafish 119'));
    },
  );

  test(
    'T7 a jump answered after a catch-up rebuild of the same chat still lands',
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
      p.messages.catchUp();
      await quiet();
      held.complete();
      await asked;
      await quiet();
      expect(p.shown(), contains('zebrafish 10'));
    },
  );
}

@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/conversation.dart';

import '../../support/deleted_chat_rig.dart';

const chatC2 = Conversation(id: 'c2', other: bora);

void main() {
  for (final deleted in [false, true]) {
    test(
      deleted
          ? 'a deleted chat does not stop another chat preview from moving'
          : 'control: the other chat preview moves',
      () async {
        final p = await startPhone();
        p.chat.conversationsResult = const Ok([chatC1, chatC2, chatG1]);
        await p.openC1();
        await p.c.read(conversationListProvider.notifier).refresh();
        await quiet();
        await p.c.read(storeSyncProvider).run();
        p.chat.feed = [
          Message(
            id: 'late-c1',
            conversationId: 'c1',
            senderId: 'u2',
            body: 'gone words',
            createdAt: DateTime.utc(2026, 1, 2),
          ),
          Message(
            id: 'late-c2',
            conversationId: 'c2',
            senderId: 'u2',
            body: 'hiker news',
            createdAt: DateTime.utc(2026, 1, 2),
          ),
        ];
        p.chat.history['c2'] = [p.chat.feed[1]];
        p.chat.holdChanges = Completer<void>();
        final held = p.chat.holdChanges!;
        final before = p.chat.changesAsked;
        final f = p.c.read(storeSyncProvider).run();
        await until('changes asked', () => p.chat.changesAsked > before);
        p.open('g1');
        await quiet();
        if (deleted) {
          await p.deleteC1();
          p.chat.history['c1'] = [];
          p.chat.conversationsResult = const Ok([chatC1, chatC2, chatG1]);
          await p.c.read(conversationListProvider.notifier).refresh();
          await quiet();
        }
        p.open('c1');
        await quiet();
        held.complete();
        await f;
        await quiet();
        final list = p.c.read(conversationListProvider).value!;
        expect(list.firstWhere((c) => c.id == 'c2').lastMessage, 'hiker news');
        if (deleted) {
          expect(
            list.firstWhere((c) => c.id == 'c1').lastMessage ?? '',
            isNot(contains('gone words')),
          );
        }
        if (deleted) {
          expect(
            await p.stored('c2'),
            contains('hiker news'),
            reason: 'the row is not even stored',
          );
        }
      },
    );
  }
}

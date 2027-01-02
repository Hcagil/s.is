// test/features/chat/delete_for_everyone_late_answer_test.dart
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';

void main() {
  Future<(Phone, Message)> boot() async {
    final p = await startPhone();
    final mine = Message(
      id: 'mine',
      conversationId: 'c1',
      senderId: 'u1',
      body: 'my secret',
      // older than 15 minutes: deleted for everyone leaves a grey line
      createdAt: DateTime.now().subtract(const Duration(hours: 1)),
    );
    p.chat.history['c1'] = [...rows('zebrafish', 120), mine];
    await p.openC1();
    await until('mine stored', () async {
      final newest = await p.store.newest('c1', limit: 500);
      return newest.any((m) => m.id == 'mine');
    });
    return (p, mine);
  }

  Future<Set<String>> ids(Phone p) async {
    final all = await p.store.newest('c1', limit: 500);
    return {for (final m in all) m.id};
  }

  test(
    'control: an answered delete for everyone keeps the placeholder row',
    () async {
      final (p, mine) = await boot();
      final call = p.messages.deleteForEveryone(mine);
      await until('asked', () => p.chat.deleteAsked == 1);
      await call;
      await quiet();
      expect(await ids(p), contains('mine'));
      final stored = await p.store.newest('c1', limit: 500);
      final storedMine = stored.firstWhere((m) => m.id == 'mine');
      expect(storedMine.body, equals(''));
    },
  );

  test(
    'answered after the member changed: no row in the next member store',
    () async {
      final (p, mine) = await boot();
      final hold = Completer<void>();
      p.chat.holdDelete = hold;
      final call = p.messages.deleteForEveryone(mine);
      await until('asked', () => p.chat.deleteAsked == 1);
      p.chat.conversationsResult = const Ok([]);
      p.chat.history.clear();
      await p.boraSignsIn();
      hold.complete();
      await call;
      await quiet();
      expect(
        await ids(p),
        isEmpty,
        reason: 'a row of the earlier member is in the next member store',
      );
    },
  );

  test('answered after the chat was deleted: no row comes back', () async {
    final (p, mine) = await boot();
    final hold = Completer<void>();
    p.chat.holdDelete = hold;
    final call = p.messages.deleteForEveryone(mine);
    await until('asked', () => p.chat.deleteAsked == 1);
    await p.deleteC1();
    hold.complete();
    await call;
    await quiet();
    expect(
      await ids(p),
      isNot(contains('mine')),
      reason: 'a row came back into the deleted chat',
    );
  });
}

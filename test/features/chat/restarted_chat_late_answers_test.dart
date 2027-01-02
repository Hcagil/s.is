@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/fakes.dart';

/// Helper that resets the chat to a clean state and refreshes the list.
Future<void> startAgain(Phone p) async {
  p.chat.history['c1'] = [];
  p.chat.conversationsResult = const Ok([chatC1, chatG1]);
  await p.c.read(conversationListProvider.notifier).refresh();
  await quiet();
}

/// Helper that simulates Bora signing in after a delete.
Future<void> setAfterDelete(Phone p) async {
  p.chat.history['c1'] = rows('bora', 3);
  await p.boraSignsIn();
  p.open('c1');
  await until('bora sees her chat', () => p.shown().contains('bora 0'));
}

void main() {
  const whatOptions = ['edit', 'photo'];
  const afterOptions = ['delete', 'next member', 'nothing (control)'];

  for (final what in whatOptions) {
    for (final after in afterOptions) {
      test('O3 $what answered after $after', () async {
        final p = await startPhone();
        // Add Maya's own message before opening.
        final mine = Message(
          id: 'mine',
          conversationId: 'c1',
          senderId: 'u1',
          body: 'zebrafish mine',
          createdAt: DateTime.now().toUtc(),
        );
        p.chat.history['c1']!.add(mine);
        await p.openC1();

        Future<void> f;
        if (what == 'edit') {
          p.chat.holdEdit();
          f = p.messages.editMessage(mine, 'zebrafish edited');
          await until('edit out', () => p.chat.edits.isNotEmpty);
        } else {
          p.chat.holdSendImage();
          f = p.messages.sendImage(chosen: pickedPng());
          await until('photo out', () => p.chat.sentImages.isNotEmpty);
        }

        if (after == 'delete') {
          p.open('g1');
          await quiet();
          await p.deleteC1();
          await startAgain(p);
        } else if (after == 'next member') {
          await setAfterDelete(p);
        } else {
          // nothing (control): do nothing between request and release
        }

        // Release the held operation.
        if (what == 'edit') {
          p.chat.releaseEdit();
        } else {
          p.chat.releaseSendImage();
        }
        await f;
        await quiet();
        await quiet();

        final rows = await p.store.newest('c1', limit: 500);
        expect(
          [
            for (final m in rows)
              if (m.id == 'mine' || m.id.startsWith('img-')) m.id,
          ],
          after == 'nothing (control)' ? isNotEmpty : isEmpty,
          reason: after == 'nothing (control)'
              ? 'control: the answer is saved'
              : 'a late answer came back into the store',
        );
      });
    }
  }

  test('F3 a restarted chat shows no deleted text as its preview', () async {
    final p = await startPhone();
    await p.openC1();
    await p.c.read(storeSyncProvider).run();

    // Prepare a deleted message that would normally appear in the preview.
    p.chat.feed = [
      Message(
        id: 'late9',
        conversationId: 'c1',
        senderId: 'u2',
        body: 'zebrafish secret',
        createdAt: DateTime.utc(2026, 1, 2),
      ),
    ];
    p.chat.holdChanges = Completer<void>();
    final held = p.chat.holdChanges!;
    final before = p.chat.changesAsked;
    final f = p.c.read(storeSyncProvider).run();

    await until('changes asked', () => p.chat.changesAsked > before);
    p.open('g1');
    await quiet();
    await p.deleteC1();
    await startAgain(p);
    held.complete();
    await f;
    await quiet();

    final list = p.c.read(conversationListProvider).value!;
    final c1 = list.firstWhere((c) => c.id == 'c1');
    expect(
      c1.lastMessage ?? '',
      isNot(contains('zebrafish')),
      reason: 'deleted text as preview',
    );
  });

  test(
    'F3 control: without a delete the changed text is the preview',
    () async {
      final p = await startPhone();
      await p.openC1();
      await p.c.read(storeSyncProvider).run();

      // Prepare a deleted message that would normally appear in the preview.
      p.chat.feed = [
        Message(
          id: 'late9',
          conversationId: 'c1',
          senderId: 'u2',
          body: 'zebrafish secret',
          createdAt: DateTime.utc(2026, 1, 2),
        ),
      ];
      p.chat.holdChanges = Completer<void>();
      final held = p.chat.holdChanges!;
      final before = p.chat.changesAsked;
      final f = p.c.read(storeSyncProvider).run();

      await until('changes asked', () => p.chat.changesAsked > before);
      // No delete, just open another chat to trigger changes
      p.open('g1');
      await quiet();
      // No deleteC1 or startAgain
      held.complete();
      await f;
      await quiet();

      final list = p.c.read(conversationListProvider).value!;
      final c1 = list.firstWhere((c) => c.id == 'c1');
      expect(
        c1.lastMessage ?? '',
        contains('zebrafish secret'),
        reason: 'changed text appears in preview',
      );
    },
  );
}

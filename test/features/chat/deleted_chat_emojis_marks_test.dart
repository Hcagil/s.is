@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/deleted_chat_rig.dart';
import '../../support/drift_stores.dart';
import 'data/store/store_harness.dart';

import 'package:sis/features/chat/data/store/drift_reaction_store.dart';
import 'package:sis/features/chat/data/store/drift_read_mark_store.dart';
import 'package:sis/features/chat/domain/read_marks.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/auth/application/session_controller.dart';

/// Helper that boots a fresh phone, stores some reactions and read marks,
/// and returns the phone, its directory and the encryption key.
Future<(Phone, Directory, String)> boot() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final p = Phone(h.dir, key);
  addTearDown(() => quit(p.c));
  await p.openC1();

  // Put reactions for two different chats.
  await DriftReactionStore(p.store).put('zebrafish119', 'u2', 's1', '🦊');
  await DriftReactionStore(p.store).put('hiker1', 'u2', 's2', '🐙');

  // Save read marks for both chats.
  final marks = [
    ReadMark(
      userId: 'u2',
      shares: true,
      readAt: DateTime.utc(2026, 3, 1),
      deliveredAt: DateTime.utc(2026, 3, 1),
    ),
  ];
  await DriftReadMarkStore(p.store).save('c1', marks);
  await DriftReadMarkStore(p.store).save('g1', marks);

  return (p, h.dir, key);
}

/// Helper that restarts the phone with the same directory and key,
/// re‑initialises the provider container and returns the new phone.
Future<Phone> restart(Phone p, Directory dir, String key) async {
  await quit(p.c);
  final q = Phone(dir, key);
  q.chat.conversationsResult = const Ok([
    chatG1,
  ]); // only g1 visible after restart
  addTearDown(() => quit(q.c));
  await q.c.read(sessionControllerProvider.future);
  await quiet();
  return q;
}

void main() {
  test(
    'after delete chat the opened reaction emojis of the chat are gone',
    () async {
      final (p, dir, key) = await boot();
      await p.deleteC1();

      // Control: emoji in the other chat still exists.
      final otherEmoji = await DriftReactionStore(p.store)
          .emojiOf('hiker1', 'u2', 's2');
      expect(
        otherEmoji,
        isNotNull,
        reason: 'emoji of the other chat should still be stored',
      );

      // Expectation: emoji of the deleted chat is gone.
      final deletedEmoji = await DriftReactionStore(p.store)
          .emojiOf('zebrafish119', 'u2', 's1');
      expect(
        deletedEmoji,
        isNull,
        reason: 'emoji of the deleted chat still stored',
      );
    },
  );

  test('after delete chat the read marks of the chat are gone', () async {
    final (p, dir, key) = await boot();
    await p.deleteC1();

    // Control: read marks in the other chat still exist.
    final otherMarks = await DriftReadMarkStore(p.store).load('g1');
    expect(
      otherMarks,
      isNotEmpty,
      reason: 'read marks of the other chat should still be stored',
    );

    // Expectation: read marks of the deleted chat are gone.
    final deletedMarks = await DriftReadMarkStore(p.store).load('c1');
    expect(
      deletedMarks,
      isEmpty,
      reason: 'read marks of the deleted chat still stored',
    );
  });

  test('after a restart the opened reaction emojis are still gone', () async {
    final (p, dir, key) = await boot();
    await p.deleteC1();
    final q = await restart(p, dir, key);

    // Expectation: emoji of the deleted chat is still gone after restart.
    final deletedEmoji = await DriftReactionStore(q.store)
        .emojiOf('zebrafish119', 'u2', 's1');
    expect(
      deletedEmoji,
      isNull,
      reason: 'emoji of the deleted chat still stored after restart',
    );
  });

  test('after a restart the read marks are still gone', () async {
    final (p, dir, key) = await boot();
    await p.deleteC1();
    final q = await restart(p, dir, key);

    // Expectation: read marks of the deleted chat are still gone after restart.
    final deletedMarks = await DriftReadMarkStore(q.store).load('c1');
    expect(
      deletedMarks,
      isEmpty,
      reason: 'read marks of the deleted chat still stored after restart',
    );
  });
}

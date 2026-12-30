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

/// Helper that damages a message row by setting its `extra` field to an
/// invalid JSON string.
Future<void> damage(Phone p, String id) => p.store.run<void>(null, (db) async {
  await db.customStatement("UPDATE messages SET extra = '{' WHERE id = '$id'");
}, write: true);

Future<(Phone, Directory, String)> boot() async {
  final h = await StoreHarness.create();
  final key = await h.newKey();
  final p = Phone(h.dir, key);
  addTearDown(() => quit(p.c));
  await p.openC1();
  await DriftReactionStore(p.store).put('zebrafish119', 'u2', 's1', '🦊');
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

void main() {
  test('a damaged row in the deleted chat does not keep the chat', () async {
    final (p, dir, key) = await boot();
    await damage(p, 'zebrafish119');
    await p.deleteC1();

    // Control: read marks in another chat still exist.
    final otherMarks = await DriftReadMarkStore(p.store).load('g1');
    expect(
      otherMarks,
      isNotEmpty,
      reason: 'read marks of the other chat should still be stored',
    );

    // Expectation: deleted chat data is gone.
    expect(
      await DriftReadMarkStore(p.store).load('c1'),
      isEmpty,
      reason: 'read marks of the deleted chat still stored',
    );
    expect(
      await p.store.messageIds('c1'),
      isEmpty,
      reason: 'rows of the deleted chat are still stored',
    );
    expect(
      await p.store.search('zebrafish'),
      isEmpty,
      reason: 'the deleted chat is still searchable',
    );
    expect(
      await DriftReadMarkStore(p.store).load('c1'),
      isEmpty,
      reason: 'read marks still stored',
    );
    expect(
      await DriftReactionStore(p.store).emojiOf('zebrafish119', 'u2', 's1'),
      isNull,
      reason: 'emoji still stored',
    );
  });

  test(
    'a damaged row in another chat does not keep the deleted chat',
    () async {
      final (p, dir, key) = await boot();
      await damage(p, 'hiker1');
      await p.deleteC1();

      // Control: read marks in another chat still exist.
      final otherMarks = await DriftReadMarkStore(p.store).load('g1');
      expect(
        otherMarks,
        isNotEmpty,
        reason: 'read marks of the other chat should still be stored',
      );

      // Expectation: deleted chat data is gone.
      expect(
        await DriftReadMarkStore(p.store).load('c1'),
        isEmpty,
        reason: 'read marks of the deleted chat still stored',
      );
      expect(
        await p.store.messageIds('c1'),
        isEmpty,
        reason: 'rows of the deleted chat are still stored',
      );
      expect(
        await p.store.search('zebrafish'),
        isEmpty,
        reason: 'the deleted chat is still searchable',
      );
      expect(
        await DriftReadMarkStore(p.store).load('c1'),
        isEmpty,
        reason: 'read marks still stored',
      );
      expect(
        await DriftReactionStore(p.store).emojiOf('zebrafish119', 'u2', 's1'),
        isNull,
        reason: 'emoji still stored',
      );
    },
  );
}

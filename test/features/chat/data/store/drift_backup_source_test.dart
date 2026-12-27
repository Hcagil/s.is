// test/features/chat/data/store/drift_backup_source_test.dart

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/data/store/drift_backup_source.dart';
import 'package:sis/features/chat/data/store/drift_message_store.dart';
import 'package:sis/features/chat/data/store/drift_reaction_store.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/backup/domain/backup.dart';

import 'store_harness.dart';

void main() {
  late StoreHarness h;
  late String key;
  late DriftMessageStore store;
  late DriftBackupSource backupSource;

  setUp(() async {
    h = await StoreHarness.create();
    key = await h.newKey();
    store = h.open(owner: 'owner-1', key: key);
    backupSource = DriftBackupSource(store);
  });

  tearDown(() async {
    await store.close();
  });

  // Helper to create a hex string of 64 'a's, 'b's, etc.
  String hex64(String ch) => List.filled(64, ch).join();

  test('own sent message appears in pending with its hash', () async {
    final msg = Message(
      id: 'm1',
      conversationId: 'c1',
      senderId: 'owner-1',
      body: 'hello',
      createdAt: at(0),
      sentHash: hex64('a'),
    );
    await store.upsertAll([msg]);

    final pending = await backupSource.pending(
      BackupRowKind.message,
      me: 'owner-1',
      version: null,
    );

    expect(pending.length, 1);
    final item = pending.first;
    expect(item.message, 'm1');
    expect(item.hash, hex64('a'));
  });

  test('received locked message appears in pending with its hash', () async {
    final msg = Message(
      id: 'm2',
      conversationId: 'c1',
      senderId: 'u2',
      body: 'hi',
      createdAt: at(1),
      sealed: hex64('b'),
    );
    await store.upsertAll([msg]);

    final pending = await backupSource.pending(
      BackupRowKind.message,
      me: 'owner-1',
      version: null,
    );

    expect(pending.length, 1);
    final item = pending.first;
    expect(item.message, 'm2');
    expect(item.hash, hex64('b'));
  });

  test('locked reaction appears in pending with its hash', () async {
    final msg = Message(
      id: 'm3',
      conversationId: 'c1',
      senderId: 'u3',
      body: 'react',
      createdAt: at(2),
      sealed: hex64('b'),
    );
    await store.upsertAll([msg]);

    final reactionStore = DriftReactionStore(store);
    await reactionStore.put('m3', 'owner-1', hex64('b'), '👍');

    final pending = await backupSource.pending(
      BackupRowKind.reaction,
      me: 'owner-1',
      version: null,
    );

    expect(pending.length, 1);
    final item = pending.first;
    expect(item.message, 'm3');
    expect(item.hash, hex64('b'));
  });

  test('edited own message updates hash in pending', () async {
    final msg1 = Message(
      id: 'm4',
      conversationId: 'c1',
      senderId: 'owner-1',
      body: 'first',
      createdAt: at(3),
      sentHash: hex64('a'),
    );
    await store.upsertAll([msg1]);

    // Edit the message
    final msg2 = Message(
      id: 'm4',
      conversationId: 'c1',
      senderId: 'owner-1',
      body: 'second',
      createdAt: at(3),
      editedAt: at(4),
      sentHash: hex64('c'),
    );
    await store.upsertAll([msg2]);

    final pending = await backupSource.pending(
      BackupRowKind.message,
      me: 'owner-1',
      version: null,
    );

    expect(pending.length, 1);
    final item = pending.first;
    expect(item.message, 'm4');
    expect(item.hash, hex64('c'));
  });

  test('deleted message does not appear in pending', () async {
    // Assuming MessageDeletion exists; if not, this test will be skipped.
    final deletion = MessageDeletion.values.first;
    final msg = Message(
      id: 'm5',
      conversationId: 'c1',
      senderId: 'owner-1',
      body: 'to delete',
      createdAt: at(5),
      deletion: deletion,
      sentHash: hex64('a'),
    );
    await store.upsertAll([msg]);

    final pending = await backupSource.pending(
      BackupRowKind.message,
      me: 'owner-1',
      version: null,
    );

    expect(pending.where((i) => i.message == 'm5').isEmpty, true);
  });

  test('markSaved removes item from pending', () async {
    final msg = Message(
      id: 'm6',
      conversationId: 'c1',
      senderId: 'owner-1',
      body: 'save me',
      createdAt: at(6),
      sentHash: hex64('a'),
    );
    await store.upsertAll([msg]);

    var pending = await backupSource.pending(
      BackupRowKind.message,
      me: 'owner-1',
      version: null,
    );
    expect(pending.length, 1);

    await backupSource.markSaved(1, [
      (message: 'm6', actor: pending.first.actor, hash: hex64('a')),
    ]);

    pending = await backupSource.pending(
      BackupRowKind.message,
      me: 'owner-1',
      version: 1,
    );
    expect(pending.where((i) => i.message == 'm6').isEmpty, true);
  });
  test('the link card is part of the saved content', () async {
    await store.upsertAll([
      Message(
        id: 'm9',
        conversationId: 'c1',
        senderId: 'owner-1',
        body: 'bak',
        createdAt: at(9),
        sentHash: 'a' * 64,
        linkPreview: LinkPreview(
          url: Uri.parse('https://example.test/kart'),
          title: 'Kart basligi',
        ),
      ),
    ]);
    final items = await DriftBackupSource(store)
        .pending(BackupRowKind.message, me: 'owner-1', version: null);
    final text = utf8.decode(items.single.content);
    expect(text, contains('https://example.test/kart'));
    expect(text, contains('Kart basligi'));
    expect(text, contains('bak'));
  });
}

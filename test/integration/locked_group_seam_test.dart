@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/application/group_locker.dart';
import 'package:sis/features/chat/application/reaction_opener.dart';
import 'package:sis/features/chat/application/text_locker.dart';
import 'package:sis/features/chat/domain/attachment.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../support/locked_phone.dart';
import '../support/reach.dart';

/// Groups between real phones over the real server: what one writes the others
/// read, the server cannot, who left cannot, and who joins can from where they
/// may. Everything written carries [mark]; it must be in no request.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late App ana, ben, cem, dan;
  late String chat;

  setUpAll(() async {
    [ana, ben, cem, dan] = [
      for (final n in ['ana', 'ben', 'cem', 'dan'])
        await App.start('gs-$n@mail.test'),
    ];
    await findByTag(ana.client, [ben.client, cem.client, dan.client]);
    chat = await ana.client.rpc(
      'start_group_conversation',
      params: {
        'title': 'Hikers',
        'members': [ben.id, cem.id],
      },
    ) as String;
  });
  tearDownAll(() async {
    for (final a in [ana, ben, cem, dan]) {
      await a.close();
    }
  });

  Future<String> say(App who, String text) async {
    final id = who.queue.enqueue(chat, body: '$mark $text').id;
    await who.drained(chat);
    return id;
  }

  /// The message as [who]'s screen gets it: at once, or after its key came.
  Future<String> heard(App who, String id) async {
    final first = await who.read(chat, id);
    if (!isLockedPlaceholder(first.body)) return first.body;
    await who.c.read(groupLockerProvider).exchange();
    return (await who.read(chat, id)).body;
  }

  Future<Map<String, dynamic>> row(String id) =>
      ana.client.from('messages').select().eq('id', id).single();

  late String first, second;

  test('a text reaches every phone and says nothing to the server', () async {
    first = await say(ana, 'one');
    second = await say(ben, 'two');
    for (final id in [first, second]) {
      final r = await row(id);
      expect(r['olm_type'], 2);
      expect(jsonEncode(r), isNot(contains(mark)));
    }
    expect(await heard(ben, first), '$mark one');
    expect(await heard(cem, first), '$mark one');
    expect(await heard(ana, second), '$mark two');
    expect(await heard(cem, second), '$mark two');
    expect((await ana.read(chat, first)).body, '$mark one');
  });

  test('a photo, an edit and a reaction', () async {
    okOf(
      await ana.queue.enqueuePhotos(chat, [
        PickedImage(bytes: photo, contentType: 'image/png', extension: 'png'),
      ], body: '$mark caption'),
    );
    final id = ana.c.read(sendQueueProvider)[chat]!.single.id;
    await ana.drained(chat);
    expect(await heard(cem, id), '$mark caption');
    final got = await cem.read(chat, id);
    expect(
      okOf(
        await cem.c
            .read(chatRepositoryProvider)
            .attachmentBytes(got.attachmentPath!),
      ),
      photo,
    );

    final edited = await ana.c
        .read(messagesProvider.notifier)
        .editMessage(await ana.read(chat, first), '$mark one, better');
    okOf(edited);
    expect(await heard(ben, first), '$mark one, better');

    final locked = okOf(
      await ben.c
          .read(textLockerProvider)
          .lockReaction(conversationId: chat, messageId: first, emoji: '🦊'),
    )!;
    okOf(
      await ben.c
          .read(reactionRepositoryProvider)
          .setLockedReaction(first, locked.ciphertext, locked.olmType),
    );
    final seen = okOf(
      await ana.c.read(reactionRepositoryProvider).reactions(chat),
    );
    expect(seen.single.emoji, '🦊');
    expect(ana.c.read(reactionStoreProvider), isNotNull);
  });

  test('who was removed cannot read what is said after', () async {
    await ana.client.rpc(
      'remove_member',
      params: {'conversation': chat, 'member': cem.id},
    );
    // Both phones still think cem is there: the server refuses, they renew.
    final id = await say(ana, 'without cem');
    final other = await say(ben, 'me too');
    expect(await heard(ben, id), '$mark without cem');
    expect(await heard(ana, other), '$mark me too');
    for (final m in [id, other]) {
      final cipher = (await row(m))['ciphertext'] as String;
      await cem.c.read(groupLockerProvider).exchange();
      final opened = await cem.c
          .read(groupEngineProvider)!
          .open(
            conversationId: chat,
            senderId: m == id ? ana.id : ben.id,
            ciphertext: cipher,
          );
      expect(opened, isA<Err<String>>());
    }
  });

  test('who joins with the history reads all of it', () async {
    await ana.client.rpc(
      'add_members',
      params: {
        'conversation': chat,
        'members': [dan.id],
        'with_history': true,
      },
    );
    final now = await say(ana, 'welcome dan');
    expect(await heard(dan, now), '$mark welcome dan');
    // The older ones: dan's phone asked while it read; the makers answer.
    await dan.c.read(groupLockerProvider).exchange();
    await ana.c.read(groupLockerProvider).exchange();
    await ben.c.read(groupLockerProvider).exchange();
    expect(await heard(dan, first), '$mark one, better');
    expect(await heard(dan, second), '$mark two');
    expect(await heard(ana, await say(dan, 'hello')), '$mark hello');
  });

  test('a new phone reads what comes, and is not handed the past', () async {
    final before = await say(ana, 'before the new phone');
    await dan.close();
    dan = await App.start('gs-dan@mail.test');
    final after = await say(ana, 'after it');
    expect(await heard(dan, after), '$mark after it');
    await dan.read(chat, before);
    await dan.c.read(groupLockerProvider).exchange();
    await ana.c.read(groupLockerProvider).exchange();
    await dan.c.read(groupLockerProvider).exchange();
    expect((await dan.read(chat, before)).body, lockedBodyPlaceholder);
  });

  test('ten texts at once from two phones: all arrive, once each', () async {
    for (var i = 0; i < 10; i++) {
      ana.queue.enqueue(chat, body: '$mark a$i');
      ben.queue.enqueue(chat, body: '$mark b$i');
    }
    await ana.drained(chat);
    await ben.drained(chat);
    final List<Message> got = okOf(
      await dan.c.read(chatRepositoryProvider).messages(chat),
    );
    await dan.c.read(groupLockerProvider).exchange();
    final again = okOf(await dan.c.read(chatRepositoryProvider).messages(chat));
    expect(again.length, got.length);
    final bodies = [for (final m in again) m.body];
    for (var i = 0; i < 10; i++) {
      expect(bodies.where((b) => b == '$mark a$i').length, 1);
      expect(bodies.where((b) => b == '$mark b$i').length, 1);
    }
  });

  test('no request held a readable word', () {
    for (final a in [ana, ben, dan]) {
      expect(a.wire.holds(utf8.encode(mark)), isFalse);
      expect(a.wire.holds(utf8.encode('🦊')), isFalse);
    }
  });
}

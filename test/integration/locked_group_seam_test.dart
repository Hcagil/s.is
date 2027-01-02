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
import 'package:sis/features/crypto/data/supabase_key_directory.dart';
import 'package:sis/features/crypto/domain/key_directory.dart';
import 'package:sis/features/crypto/data/olm_peek.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/drift_stores.dart';
import '../support/key_directory_fakes.dart';
import '../support/locked_phone.dart';
import '../support/reach.dart';
import '../support/service_key.dart';

/// Groups between real phones over the real server: what one writes the others
/// read, the server cannot, who left cannot, and who joins can from where they
/// may. The notification of a message says it too. Everything written carries [mark]; it must be in no request.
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

  /// What the notification of message [id] says on [who]'s phone: the server's own push targets, opened with nothing but that phone's store. [key]: whether the session's key came along; [picture] gets the key of its small picture.
  Future<String?> notice(
    App who,
    String id, {
    required bool key,
    void Function(String key)? picture,
  }) async {
    final service = SupabaseClient(
      const String.fromEnvironment(
        'SUPABASE_TEST_URL',
        defaultValue: 'http://host.docker.internal:54321',
      ),
      serviceKey(),
    );
    addTearDown(service.dispose);
    final targets =
        await service.rpc('push_targets', params: {'message_id': id}) as List;
    final t = targets.singleWhere(
      (t) => t['user_id'] == who.id,
    ) as Map<String, dynamic>;
    expect(jsonEncode(t), isNot(contains(mark)));
    expect(t['key_ciphertext'], key ? isNotNull : isNull);
    return peekEncryptedText(
      storePath: storeFileIn(who.dir).path,
      storeKeyHex: 'cd' * 32,
      pickleKey: FakePickleKeys.key,
      ownerId: who.id,
      conversationId: chat,
      messageId: id,
      ciphertext: t['ciphertext'] as String,
      olmType: t['olm_type'] as int,
      senderKey: t['sender_key'] as String?,
      senderId: t['sender_id'] as String?,
      groupKey: key
          ? (
              ciphertext: t['key_ciphertext'] as String,
              olmType: t['key_olm_type'] as int,
            )
          : null,
      onPicture: (p) => picture?.call(p.key),
    );
  }

  late String first, second;

  test('a text reaches every phone and says nothing to the server', () async {
    await ben.client.rpc(
      'register_device_token',
      params: {
        'device_token': 'gs-push-${ben.id}',
        'device_platform': 'android',
        'shows_itself': true,
      },
    );
    first = await say(ana, 'one');
    expect(await notice(ben, first, key: true), '$mark one');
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
    String? opens;
    expect(
      await notice(ben, id, key: false, picture: (k) => opens = k),
      '$mark caption',
    );
    expect(await heard(cem, id), '$mark caption');
    final got = await cem.read(chat, id);
    expect(got.attachmentPath, endsWith('#k=$opens'));
    expect(
      okOf(
        await cem.c
            .read(chatRepositoryProvider)
            .attachmentBytes(got.attachmentPath!),
      ),
      photo,
    );

    // Only the open chat's messages can be edited.
    ana.c.read(openConversationProvider.notifier).open(chat);
    ana.c.listen(messagesProvider, (_, _) {});
    await ana.c.read(messagesProvider.future);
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

  group('a member with an older app', () {
    // Dan's phone says it cannot open group messages, as an older app does.
    Future<void> older() async => okOf(
      await SupabaseKeyDirectory(dan.client).setLockLevel(lockLevelGroups - 1),
    );
    Future<void> updated() async => okOf(
      await SupabaseKeyDirectory(dan.client).setLockLevel(lockLevelGroups),
    );
    tearDown(updated);

    test('a new group stays readable until they update, then locks', () async {
      await older();
      final mixed = await ana.client.rpc(
        'start_group_conversation',
        params: {
          'title': 'Mixed',
          'members': [ben.id, dan.id],
        },
      ) as String;
      Future<Map<String, dynamic>> sent(App who, String text) async {
        final id = who.queue.enqueue(mixed, body: text).id;
        await who.drained(mixed);
        return ana.client.from('messages').select().eq('id', id).single();
      }

      final plain = await sent(ana, 'readable for now');
      expect(plain['ciphertext'], isNull);
      expect((await dan.read(mixed, plain['id'])).body, 'readable for now');

      await updated();
      ana.c.read(groupLockerProvider).stale(mixed);
      final locked = await sent(ana, '$mark locked now');
      expect(locked['olm_type'], 2);
      // Ben's phone still thinks the group is readable: the server refuses, it locks and sends by itself.
      final late = await sent(ben, '$mark me as well');
      expect(late['olm_type'], 2);
      for (final (r, text) in [
        (locked, '$mark locked now'),
        (late, '$mark me as well'),
      ]) {
        await dan.read(mixed, r['id']);
        await dan.c.read(groupLockerProvider).exchange();
        expect((await dan.read(mixed, r['id'])).body, text);
      }
      // What was said before stays as it was.
      expect((await dan.read(mixed, plain['id'])).body, 'readable for now');
    });

    test('in a locked group they read it all once they update', () async {
      await older();
      final id = await say(ana, 'for later');
      expect((await row(id))['olm_type'], 2);
      final now = await dan.read(chat, id);
      expect(now.body, anyOf(lockedBodyPlaceholder, '$mark for later'));
      await updated();
      await dan.read(chat, id);
      await dan.c.read(groupLockerProvider).exchange();
      await ana.c.read(groupLockerProvider).exchange();
      await dan.c.read(groupLockerProvider).exchange();
      expect((await dan.read(chat, id)).body, '$mark for later');
    });
  });

  test('no request held a readable word', () {
    for (final a in [ana, ben, dan]) {
      expect(a.wire.holds(utf8.encode(mark)), isFalse);
      expect(a.wire.holds(utf8.encode('🦊')), isFalse);
    }
  });
}

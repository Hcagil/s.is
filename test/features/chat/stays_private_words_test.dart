import 'dart:async';

import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:flutter_test/flutter_test.dart' as ft show group;

import '../../support/stays_private_rig.dart';
import '../../support/reaction_fakes.dart';
import '../../support/memory_send_queue_store.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/draft_store.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

Future<void> wait(WidgetTester t) async {
  await hop(t);
  await t.pump(const Duration(seconds: 10));
  await hop(t);
}

void noKeys(Rig r) => r.dir.identityAnswer = const Ok(null);

const titled = Ok([Conversation(id: 'c1', title: 'Trip', other: bob), group]);

class KillQueue extends MemorySendQueueStore {
  bool dead = false;
  @override
  Future<void> save(String userId, List<QueuedRecord> records) =>
      dead ? Completer<void>().future : super.save(userId, records);
}

class Drafts implements DraftStore {
  final rows = <String, String>{};
  void Function(String text)? onSave;
  @override
  Future<StoredDraft?> load(String userId, String conversationId) async {
    await Future<void>.value();
    final r = rows[conversationId];
    return r == null ? null : StoredDraft(text: r);
  }

  @override
  Future<void> save(
    String userId,
    String conversationId,
    String text,
    String? replyToId,
  ) async {
    await Future<void>.value();
    if (text.isEmpty && replyToId == null) {
      rows.remove(conversationId);
    } else {
      rows[conversationId] = text;
    }
    onSave?.call(text);
  }
}

void main() {
  ft.group('GROUP A "exact words"', () {
    for (final pair in [
      (
        'en',
        "Not sent. This person can't receive locked messages right now. Try again after they open SIS.",
      ),
      (
        'tr',
        "Gönderilmedi. Bu kişi şu an kilitli mesaj alamıyor. SIS'i açtıktan sonra tekrar deneyin.",
      ),
    ]) {
      final lang = pair.$1;
      final words = pair.$2;
      testWidgets('send $lang', (t) async {
        failureLanguage = lang;
        addTearDown(() => failureLanguage = 'en');
        final a = Rig(mark: Mark(), answer: noKeys);
        await hop(t);
        a.q.enqueue('c1', body: 'secret plan');
        await wait(t);
        expect(a.notice('c1')?.message, words);
      });

      testWidgets('edit $lang', (t) async {
        failureLanguage = lang;
        addTearDown(() => failureLanguage = 'en');
        final a = Rig(mark: Mark(), answer: noKeys);
        final m = Message(
          id: 'm1',
          conversationId: 'c1',
          senderId: me.userId,
          body: 'old words',
          createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
        );
        a.chat.history['c1'] = [m];
        await hop(t);
        await a.open(t, 'c1');
        final f = a.c
            .read(messagesProvider.notifier)
            .editMessage(m, 'new words');
        await wait(t);
        final r = await f;
        expect((r as Err<Message>).failure.message, words);
      });

      testWidgets('forward $lang', (t) async {
        failureLanguage = lang;
        addTearDown(() => failureLanguage = 'en');
        final a = Rig(mark: Mark(), answer: noKeys);
        final source = Message(
          id: 'src1',
          conversationId: 'g1',
          senderId: 'u2',
          body: 'see you',
          createdAt: DateTime(2026, 10, 19),
        );
        a.chat.history['g1'] = [source];
        await hop(t);
        await a.open(t, 'g1');
        final f = a.c.read(messagesProvider.notifier).forward(source, ['c1']);
        await wait(t);
        final r = await f;
        expect((r as Err<void>).failure.message, words);
      });

      testWidgets('reaction $lang', (t) async {
        failureLanguage = lang;
        addTearDown(() => failureLanguage = 'en');
        final reactions = ReactionFake();
        final a = Rig(
          mark: Mark(),
          answer: noKeys,
          extra: [reactionRepositoryProvider.overrideWithValue(reactions)],
        );
        a.chat.history['c1'] = [
          Message(
            id: 'm1',
            conversationId: 'c1',
            senderId: 'u2',
            body: 'hello',
            createdAt: DateTime.now(),
          ),
        ];
        await hop(t);
        await a.open(t, 'c1');
        a.c.listen(reactionsProvider, (_, _) {});
        await hop(t);
        final f = a.c.read(reactionsProvider.notifier).react('m1', '👍');
        await wait(t);
        final r = await f;
        expect((r as Err<void>).failure.message, words);
        expect(reactions.setCalls, isEmpty);
      });
    }
  });

  ft.group('GROUP B "second list read"', () {
    for (var i = 1; i <= 4; i++) {
      testWidgets('case $i', (t) async {
        final mark = Mark();
        var asked = false;
        final a = Rig(
          mark: mark,
          answer: (r) => r.chat.conversationsResult = titled,
        );
        mark.onAsk = () {
          asked = true;
          switch (i) {
            case 1:
              a.chat.conversationsResult = const Ok([direct, group]);
              break;
            case 2:
              a.chat.conversationsResult = const Ok([direct, group]);
              a.dir.identityAnswer = const Ok(null);
              break;
            case 3:
              a.chat.conversationsResult = const Err(offline);
              break;
            case 4:
              a.chat.conversationsResult = const Ok([direct, group]);
              a.switchAccount();
              break;
          }
        };
        await hop(t);
        final m = a.q.enqueue('c1', body: 'secret plan');
        await wait(t);
        expect(asked, isTrue, reason: 'setup');
        expect(a.plain, isEmpty);
        switch (i) {
          case 1:
            expect(a.enc.sends.single.id, m.id);
            expect(a.queued('c1'), isEmpty);
            break;
          case 2:
            expect(a.enc.sends, isEmpty);
            expect(a.draft('c1'), 'secret plan');
            break;
          case 3:
            expect(a.enc.sends, isEmpty);
            expect(
              a.queued('c1').contains(m.id) || a.draft('c1') == 'secret plan',
              isTrue,
              reason: 'the text is lost',
            );
            break;
          case 4:
            expect(a.enc.sends, isEmpty);
            break;
        }
      });
    }
  });

  ft.group('GROUP C "two refused texts while another text is in the box"', () {
    testWidgets('drafts ordering', (t) async {
      final a = Rig(
        answer: noKeys,
        extra: [draftStoreProvider.overrideWithValue(Drafts())],
      );
      await hop(t);
      a.q.enqueue('c1', body: 'first');
      a.q.enqueue('c1', body: 'second');
      // Typed after sending, before the refusals come back.
      a.c.read(draftsProvider.notifier).setText('c1', 'typed');
      expect(a.queued('c1'), hasLength(2), reason: 'setup: not yet refused');
      await wait(t);
      final d = a.draft('c1');
      for (final it in ['first', 'second', 'typed']) {
        expect(d.split(it).length, 2, reason: d);
      }
      expect(d.indexOf('first') < d.indexOf('second'), isTrue, reason: d);
      expect(d.indexOf('second') < d.indexOf('typed'), isTrue, reason: d);
      expect(a.queued('c1'), isEmpty);
      expect(a.plain, isEmpty);
    });
  });

  ft.group(
    'GROUP D "app killed between the box and the waiting list: nothing lost"',
    () {
      testWidgets('draft persistence across kill', (t) async {
        final queue = KillQueue();
        final drafts = Drafts();
        drafts.onSave = (s) {
          if (s.contains('secret plan')) queue.dead = true;
        };
        final a = Rig(
          queue: queue,
          answer: noKeys,
          extra: [draftStoreProvider.overrideWithValue(drafts)],
        );
        await hop(t);
        a.q.enqueue('c1', body: 'secret plan');
        await wait(t);
        expect(queue.dead, isTrue, reason: 'setup');
        a.c.dispose();
        await t.pump(const Duration(seconds: 30));
        queue.dead = false;
        drafts.onSave = null;
        final b = Rig(
          queue: queue,
          answer: noKeys,
          extra: [draftStoreProvider.overrideWithValue(drafts)],
        );
        await wait(t);
        expect(drafts.rows['c1'] ?? '', contains('secret plan'));
        expect(b.plain, isEmpty);
      });
    },
  );
}

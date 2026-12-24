import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/chat_drafts.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/send_queue_store.dart';

import '../../support/memory_send_queue_store.dart';
import '../../support/waiting_server.dart';
import 'encrypted_send_controller_test.dart' hide main;

Future<App> startFailing(WidgetTester t, Failure f) async {
  final store = MemorySendQueueStore();
  await store.save('u1', [
    QueuedRecord(
      id: 'm1',
      conversationId: 'c1',
      body: 'from before',
      createdAt: DateTime.now(),
    ),
  ]);
  final a = App(store);
  a.chat.conversationsResult = Err(f);
  a.c.listen(conversationListProvider, (_, _) {});
  await hop(t);
  return a;
}

void recover(App a) {
  a.chat.conversationsResult = const Ok([Conversation(id: 'c1', other: bob)]);
}

Future<void> passTime(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds; i++) {
    await t.pump(const Duration(seconds: 1));
    await hop(t);
  }
}

Future<void> end(WidgetTester t, App a) async {
  a.c.dispose();
  await t.pump(const Duration(minutes: 3));
}

void main() {
  testWidgets(
    'an old 503 does not keep using up the tries while the phone is only offline',
    (WidgetTester t) async {
      final a = await startFailing(
        t,
        (await t.runAsync(() => failureFor(503)))!,
      );
      await passTime(t, 3);
      a.chat.conversationsResult = const Err(
        NetworkFailure('No connection', retryable: true),
      );
      // 20 minutes without a connection: far more than 15 tries.
      for (var i = 0; i < 240; i++) {
        await t.pump(const Duration(seconds: 5));
        await hop(t);
      }
      expect(
        a.chat.listReads,
        greaterThan(15),
        reason: 'setup: the tries were made',
      );
      expect(a.enc.sends, isEmpty);
      recover(a);
      await passTime(t, 120);
      expect(
        [for (final s in a.enc.sends) s.id],
        ['m1'],
        reason: 'the text stepped aside on an old 503',
      );
      await end(t, a);
    },
  );

  testWidgets(
    'a locked edit after a failed list load works once the server recovers',
    (WidgetTester t) async {
      final a = App(MemorySendQueueStore());
      final m = Message(
        id: 'm1',
        conversationId: 'c1',
        senderId: me.userId,
        body: 'x',
        createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      a.chat.history['c1'] = [m];
      a.enc.rows['m1'] = m;
      a.chat.conversationsResult = Err(
        (await t.runAsync(() => failureFor(503)))!,
      );
      a.c.listen(conversationListProvider, (_, _) {});
      await hop(t);
      await a.open(t, 'c1');
      recover(a);
      final r = await a.c
          .read(messagesProvider.notifier)
          .editMessage(m.withPlain('old', null), 'new');
      await hop(t);
      expect(
        r,
        isA<Ok<Message>>(),
        reason: 'refused because of an old list error',
      );
      expect(a.enc.edits.single.id, 'm1');
      await end(t, a);
    },
  );
  for (final name in ['503', 'no connection']) {
    testWidgets(
      '$name: a restored waiting text goes out once the server recovers',
      (WidgetTester t) async {
        final Failure f = name == '503'
            ? (await t.runAsync(() => failureFor(503)))!
            : const NetworkFailure('No connection', retryable: true);
        final a = await startFailing(t, f);
        expect(a.enc.sends, isEmpty);
        // The queue's first try must fail while the server is still down.
        await passTime(t, 3);
        expect(a.queued('c1'), ['m1'], reason: 'setup: the text is waiting');
        recover(a);
        await passTime(t, 120);
        expect(
          [for (final s in a.enc.sends) s.id],
          ['m1'],
          reason: 'stuck behind the old error',
        );
        expect(a.queued('c1'), isEmpty);
        await end(t, a);
      },
    );
  }

  testWidgets(
    'while the server still answers 503, every try reads the list again',
    (WidgetTester t) async {
      final a = await startFailing(
        t,
        (await t.runAsync(() => failureFor(503)))!,
      );
      await passTime(t, 30);
      expect(
        a.chat.listReads,
        greaterThanOrEqualTo(3),
        reason: 'the tries are used up on one old answer',
      );
      expect(a.enc.sends, isEmpty);
      await end(t, a);
    },
  );

  testWidgets('a final refusal of the list behaves as before', (
    WidgetTester t,
  ) async {
    final a = await startFailing(t, const DeniedFailure());
    final reads = a.chat.listReads;
    await passTime(t, 60);
    expect(a.enc.sends, isEmpty);
    expect(a.chat.sent, isEmpty);
    expect(a.queued('c1'), isEmpty);
    expect(
      a.c.read(draftsProvider.notifier).draftFor('c1').text,
      'from before',
    );
    expect(a.chat.listReads, lessThanOrEqualTo(reads + 1));
    await end(t, a);
  });
}

import 'package:flutter_test/flutter_test.dart';

import '../../support/stays_private_rig.dart';
import '../../support/memory_send_queue_store.dart';

import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';

void main() {
  // A) once private chat, send, $name: nothing plain, the text waits, then goes once locked
  for (final (name, answer) in [...plainAnswers, ...failedLookups]) {
    testWidgets(
      'a once private chat, send, $name: nothing plain, the text waits, then goes once locked',
      (t) async {
        final queue = MemorySendQueueStore();
        final mark = Mark();
        final a = Rig(queue: queue, mark: mark, answer: answer);
        await hop(t);
        final m = a.q.enqueue('c1', body: 'secret plan');
        await hop(t);
        await t.pump(const Duration(seconds: 10));
        await hop(t);
        expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
        expect(a.enc.sends, isEmpty);
        expect(a.queued('c1'), [m.id]);
        a.c.dispose();
        await t.pump(const Duration(seconds: 30));
        final b = Rig(queue: queue, mark: mark);
        await hop(t);
        await t.pump(const Duration(seconds: 1));
        await hop(t);
        expect(b.plain, isEmpty, reason: 'sent in plain: ${b.plain}');
        expect(b.enc.sends.single.id, m.id);
        expect(b.queued('c1'), isEmpty);
        await settle(t);
      },
    );
  }

  // B) once private chat, retry after a restart, $name: nothing plain
  for (final (name, answer) in plainAnswers) {
    testWidgets(
      'a once private chat, retry after a restart, $name: nothing plain',
      (t) async {
        final queue = MemorySendQueueStore();
        final mark = Mark();
        final a = Rig(
          queue: queue,
          mark: mark,
          answer: (r) => r.dir.identityAnswer = const Err(offline),
        );
        await hop(t);
        final m = a.q.enqueue('c1', body: 'first try');
        await hop(t);
        expect(a.enc.sends, isEmpty, reason: 'setup');
        expect(a.plain, isEmpty, reason: 'setup');
        a.c.dispose();
        await t.pump(const Duration(seconds: 30));
        final b = Rig(queue: queue, mark: mark, answer: answer);
        await hop(t);
        await t.pump(const Duration(seconds: 10));
        await hop(t);
        expect(b.plain, isEmpty, reason: 'sent in plain: ${b.plain}');
        expect(b.queued('c1'), [m.id]);
        await settle(t);
      },
    );
  }

  // C) saved locked bytes, $name: the same bytes go out
  for (final (name, answer) in [...plainAnswers, ...failedLookups]) {
    testWidgets('saved locked bytes, $name: the same bytes go out', (t) async {
      final queue = MemorySendQueueStore();
      final mark = Mark(private: false);
      final a = Rig(queue: queue, mark: mark);
      a.enc.sendAnswers.add(const Err(offline));
      await hop(t);
      a.q.enqueue('c1', body: 'once');
      await hop(t);
      final bytes = a.enc.sends.single.ciphertext;
      a.c.dispose();
      await t.pump(const Duration(seconds: 30));
      final b = Rig(queue: queue, mark: mark, answer: answer);
      await hop(t);
      await t.pump(const Duration(seconds: 1));
      await hop(t);
      expect(b.plain, isEmpty, reason: 'sent in plain: ${b.plain}');
      expect(b.enc.sends.single.ciphertext, bytes);
      expect(b.engine.encrypts, isEmpty);
      await settle(t);
    });
  }

  // D) the mark cannot be read
  for (final (name, answer) in [...plainAnswers, ...failedLookups]) {
    testWidgets('the mark cannot be read, $name: the text waits, never plain', (
      t,
    ) async {
      final queue = MemorySendQueueStore();
      final mark = Mark()..broken = true;
      final a = Rig(queue: queue, mark: mark, answer: answer);
      await hop(t);
      final m = a.q.enqueue('c1', body: 'secret plan');
      await hop(t);
      await t.pump(const Duration(seconds: 10));
      await hop(t);
      expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
      expect(a.enc.sends, isEmpty);
      expect(a.queued('c1'), [m.id]);
      a.c.dispose();
      await t.pump(const Duration(seconds: 30));
      mark.broken = false;
      final b = Rig(queue: queue, mark: mark);
      await hop(t);
      await t.pump(const Duration(seconds: 1));
      await hop(t);
      expect(b.plain, isEmpty, reason: 'sent in plain: ${b.plain}');
      expect(b.enc.sends.single.id, m.id);
      expect(b.queued('c1'), isEmpty);
      await settle(t);
    });
  }

  // E) control, never private chat, $name: goes plain as today
  for (final (name, answer) in plainAnswers) {
    testWidgets('control, never private chat, $name: goes plain as today', (
      t,
    ) async {
      final a = Rig(mark: Mark(private: false), answer: answer);
      await hop(t);
      a.q.enqueue('c1', body: 'hello');
      await hop(t);
      expect(a.chat.sent.single.body, 'hello');
      expect(a.enc.sends, isEmpty);
      await settle(t);
    });
  }

  // F) control, a group whose title changed: plain as today
  testWidgets('control, a group whose title changed: plain as today', (
    t,
  ) async {
    final a = Rig(
      answer: (r) => r.chat.conversationsResult = const Ok([
        direct,
        Conversation(id: 'g1', title: 'Renamed', other: bob),
      ]),
    );
    await hop(t);
    a.q.enqueue('g1', body: 'hi all');
    await hop(t);
    expect(a.chat.sent.single.body, 'hi all');
    expect(a.enc.sends, isEmpty);
    await settle(t);
  });

  // G) control, a group: plain as today
  testWidgets('control, a group: plain as today', (t) async {
    final a = Rig();
    await hop(t);
    a.q.enqueue('g1', body: 'hi all');
    await hop(t);
    expect(a.chat.sent.single.body, 'hi all');
    expect(a.enc.sends, isEmpty);
    await settle(t);
  });
}

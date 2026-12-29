import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/encrypted_reply.dart';

import '../../support/stays_private_rig.dart';

void main() {
  const replyId = 'a0000000-0000-4000-8000-000000000001';

  final cases = [
    for (final (name, answer) in plainAnswers) ...[
      (name, answer, true, false),
      ('$name, the mark cannot be read', answer, true, true),
      ('control, never private: $name', answer, false, false),
    ],
  ];

  for (final (name, answer, marked, unreadable) in cases) {
    Mark mark() => Mark(private: marked)..broken = unreadable;

    testWidgets('edit: $name', (WidgetTester t) async {
      final a = Rig(mark: mark(), answer: answer);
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
      final f = a.c.read(messagesProvider.notifier).editMessage(m, 'new words');
      await hop(t);
      await f;
      if (marked) {
        expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
      } else {
        expect(
          a.plain,
          isNotEmpty,
          reason: 'control: the rig must see a plain send',
        );
      }
      await settle(t);
    });

    testWidgets('forward: $name', (WidgetTester t) async {
      final source = Message(
        id: 'src1',
        conversationId: 'g1',
        senderId: 'u2',
        body: 'see you there',
        createdAt: DateTime(2026, 10, 19),
      );
      final a = Rig(mark: mark(), answer: answer);
      a.chat.history['g1'] = [source];
      await hop(t);
      await a.open(t, 'g1');
      final f = a.c.read(messagesProvider.notifier).forward(source, ['c1']);
      await hop(t);
      await f;
      if (marked) {
        expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
      } else {
        expect(
          a.plain,
          isNotEmpty,
          reason: 'control: the rig must see a plain send',
        );
      }
      await settle(t);
    });

    testWidgets('notification reply: $name', (WidgetTester t) async {
      final intake = Intake()
        ..waiting.add(
          const PendingReply(
            id: replyId,
            conversationId: 'c1',
            userId: 'u1',
            text: 'on my way',
          ),
        );
      final a = Rig(mark: mark(), answer: answer, intake: intake);
      await hop(t);
      await t.pump(const Duration(seconds: 10));
      await hop(t);
      if (marked) {
        expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
        expect(a.queued('c1'), [replyId]);
      } else {
        expect(
          a.plain,
          isNotEmpty,
          reason: 'control: the rig must see a plain send',
        );
      }
      await settle(t);
    });
  }
}

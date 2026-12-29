import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/application/message_opener.dart';
import 'package:sis/features/chat/domain/encrypted_message_repository.dart';
import 'package:sis/features/chat/domain/message.dart';

import '../../support/opener_fakes.dart' show ct;
import '../../support/stays_private_rig.dart';

/// The opener reads a locked text of c1 and its mark write fails.
Future<void> openLocked(WidgetTester t, Rig a, Mark mark) async {
  final f = a.c.read(messageOpenerProvider).open([
    Message(
      id: 'l1',
      conversationId: 'c1',
      senderId: 'u2',
      body: lockedBodyPlaceholder,
      createdAt: DateTime.utc(2026, 1, 2),
      ciphertext: ct('l1'),
      olmType: 1,
    ),
  ]);
  await hop(t);
  await f;
  expect(mark.calls, contains('markHeld:c1'), reason: 'setup: write tried');
  expect(mark.held, isEmpty, reason: 'setup: nothing kept');
}

void check(Rig a, bool opened) {
  if (opened) {
    expect(a.plain, isEmpty, reason: 'sent in plain: ${a.plain}');
  } else {
    expect(a.plain, isNotEmpty, reason: 'control: the rig sees a plain send');
  }
}

void main() {
  for (final opened in [true, false]) {
    for (final (name, answer) in plainAnswers) {
      final label = opened ? name : 'control, nothing opened: $name';

      testWidgets('send: $label', (WidgetTester t) async {
        final mark = Mark(private: false)..failWrites = true;
        final a = Rig(mark: mark, answer: answer);
        await hop(t);
        await a.open(t, 'c1');
        if (opened) await openLocked(t, a, mark);
        a.q.enqueue('c1', body: 'secret plan');
        await hop(t);
        check(a, opened);
        await settle(t, a);
      });

      testWidgets('edit: $label', (WidgetTester t) async {
        final mark = Mark(private: false)..failWrites = true;
        final a = Rig(mark: mark, answer: answer);
        // Prepare message in history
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
        if (opened) await openLocked(t, a, mark);
        final f = a.c
            .read(messagesProvider.notifier)
            .editMessage(m, 'new words');
        await hop(t);
        await f;
        check(a, opened);
        await settle(t, a);
      });

      testWidgets('forward: $label', (WidgetTester t) async {
        final mark = Mark(private: false)..failWrites = true;
        final a = Rig(mark: mark, answer: answer);
        // Prepare source message in history
        final src = Message(
          id: 'src1',
          conversationId: 'g1',
          senderId: 'u2',
          body: 'see you there',
          createdAt: DateTime(2026, 10, 19),
        );
        a.chat.history['g1'] = [src];
        await hop(t);
        await a.open(t, 'g1');
        if (opened) await openLocked(t, a, mark);
        final f = a.c.read(messagesProvider.notifier).forward(src, ['c1']);
        await hop(t);
        await f;
        check(a, opened);
        await settle(t, a);
      });
    }
  }
}

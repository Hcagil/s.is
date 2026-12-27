import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';

import '../../../support/marks_page_host.dart';
import '../../../support/mock_viewer_host.dart' show scene;

void main() {
  const text = 'Chat list: 2 right, 1 wrong (screen 2)';
  final resend = find.text('Resend');

  scene(
    'look 43, 44: all marked: Send marks; one tap sends one line and the button goes',
    (t) async {
      final m = MarksPageHost();
      await m.open(t);
      expect(m.sendButton, findsNothing);
      await m.mark(t, 1, 'rw-');
      expect(
        m.sendButton,
        findsNothing,
        reason: 'one screen is not marked yet',
      );
      await m.mark(t, 1, 'rwr');
      expect(m.sendButton, findsOneWidget);
      expect(find.text('Send marks: Chat list'), findsOneWidget);
      expect(m.lines, isEmpty, reason: 'nothing goes without his tap');
      await m.tapSend(t);
      expect([for (final l in m.lines) l['text']], [text]);
      expect(m.sendButton, findsNothing);
      await m.confirm(t, m.h.repo.nextUpSeq - 1);
      expect(find.text('Marks sent: Chat list'), findsOneWidget);
      expect(m.sendButton, findsNothing);
    },
  );

  scene('look 48: a mark changed after sending brings the send button back', (
    t,
  ) async {
    final m = MarksPageHost();
    await m.open(t);
    await m.mark(t, 1, 'rwr');
    await m.tapSend(t);
    expect(m.sendButton, findsNothing);
    await m.mark(t, 1, 'rrr');
    expect(find.text('Send marks: Chat list'), findsOneWidget);
    expect(find.text('Marks sent: Chat list'), findsNothing);
    await m.tapSend(t);
    expect(m.lines.last['text'], 'Chat list: 3 right, none wrong');
  });

  scene('look 45: no way to the computer: Sending marks', (t) async {
    final m = MarksPageHost();
    await m.open(t);
    await m.mark(t, 1, 'rwr');
    await m.tapSend(t);
    // The computer is off: it does not answer.
    await t.pump(const Duration(minutes: 1));
    await m.settle(t);
    expect(find.text('Sending marks: Chat list'), findsOneWidget);
    expect(find.text('Marks sent: Chat list'), findsNothing);
    expect(find.text('Marks not sent: Chat list'), findsNothing);
    expect(resend, findsNothing);
  });

  scene(
    'look 46, 47: refused: Marks not sent, the reason, Resend, also when opened again; Resend once sends them once',
    (t) async {
      final m = MarksPageHost();
      await m.open(t);
      m.h.repo.sendResult = const Err(DeniedFailure());
      await m.mark(t, 1, 'rwr');
      await m.tapSend(t);
      void refused() {
        expect(find.text('Marks not sent: Chat list'), findsOneWidget);
        expect(
          find.text("You don't have permission to do that."),
          findsOneWidget,
        );
        expect(resend, findsOneWidget);
      }

      refused();
      final tries = m.lines.length;
      await m.reopen(t);
      refused();
      expect(
        Uri.decodeComponent(m.shown.last.toString()),
        contains('rwr'),
        reason: 'the page gets his marks back',
      );
      expect(m.lines, hasLength(tries), reason: 'not sent again by itself');
      m.h.repo.sendResult = null;
      await t.tap(resend);
      await m.settle(t);
      expect(find.text('Marks not sent: Chat list'), findsNothing);
      expect(resend, findsNothing);
      expect(m.lines, hasLength(tries + 1), reason: 'sent once more');
      expect(
        {for (final l in m.lines) l['answer_id']},
        hasLength(1),
        reason: 'the same id',
      );
      expect(m.lines.last['text'], text);
    },
  );
}

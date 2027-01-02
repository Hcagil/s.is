@Timeout(Duration(minutes: 3))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_delete_controller.dart';

import '../../support/deleted_chat_rig.dart';

const chatC2 = Conversation(id: 'c2', other: bora);

void main() {
  for (final deleted in [false, true]) {
    test(
      deleted
          ? 'a search hit opens while another chat delete is accepted'
          : 'control: a search hit opens with a slow answer',
      () async {
        final p = await startPhone();
        p.chat.conversationsResult = const Ok([chatC1, chatC2, chatG1]);
        p.chat.history['c2'] = rows('otter', 2, conv: 'c2');
        await p.c.read(sessionControllerProvider.future);
        if (deleted) {
          p.c.read(chatDeleteProvider.notifier).start([chatC2]); // not awaited
        }
        await p.openC1();
        final anchor = p.chat.history['c1']![10];
        expect(
          p.shown(),
          isNot(contains(anchor.body)),
          reason: 'fixture: the hit is old, not on screen yet',
        );
        expect(
          p.del.calls,
          isNot(contains('hide:c2')),
          reason: 'fixture: delete still in its undo time',
        );
        final held = p.chat.holdAround();
        final asked = p.messages.jumpToAround(anchor);
        await until(
          'jump asked',
          () => p.chat.calls.any((c) => c.startsWith('around:c1:')),
        );
        if (deleted) {
          await until('server delete', () => p.del.calls.contains('hide:c2'));
        } else {
          await Future<void>.delayed(const Duration(seconds: 5));
        }
        await quiet();
        held.complete();
        await asked;
        await quiet();
        expect(
          p.shown(),
          contains(anchor.body),
          reason: 'the tapped search hit never appeared',
        );
      },
    );
  }
}

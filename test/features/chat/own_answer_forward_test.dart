@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/message_store.dart';

import '../../support/store_spy.dart';
import 'stale_page_controller_test.dart' show App, start, until, quiet;

class _NoStamp extends SpyStore {
  _NoStamp(super.inner);
  bool broken = false;
  @override
  Future<DeleteStamp> deleteStamp() async {
    if (broken) throw const StoreWriteException();
    return super.deleteStamp();
  }
}

Message src() => Message(
  id: 'src1',
  conversationId: 'g1',
  senderId: 'u2',
  body: 'zebrafish forward',
  createdAt: DateTime.utc(2026, 1, 1),
);

Message mine() => Message(
  id: 'mine',
  conversationId: 'g1',
  senderId: 'u1',
  body: 'plain mine',
  createdAt: DateTime.now().toUtc(),
);

Future<(App, _NoStamp)> setup(bool broken) async {
  final a0 = await start();
  a0.c.dispose();
  final spy = _NoStamp(a0.store);
  final a = App(a0.store, a0.chat, spy);
  a.chat.history['g1'] = [src(), mine()];
  await a.c.read(sessionControllerProvider.future);
  a.c.read(openConversationProvider.notifier).open('g1');
  a.c.listen(messagesProvider, (_, _) {});
  await until(
    'g1 on screen',
    () => (a.c.read(messagesProvider).value ?? []).length == 2,
  );
  await quiet();
  spy.broken = broken;
  return (a, spy);
}

void main() {
  for (final stamp in [false, true]) {
    for (final after in ['nothing', 'delete', 'sign out']) {
      test('forward, stamp unreadable $stamp, after $after', () async {
        final (a, _) = await setup(stamp);
        final gate = Completer<void>();
        a.enc.hold = gate.future;
        final m = a.c.read(messagesProvider.notifier);
        final f = m.forward(src(), ['c1']);
        await until('send out', () => a.enc.sends.isNotEmpty);
        if (after == 'delete') {
          m.forgetChat('c1');
          await a.store.deleteConversation('c1');
        }
        if (after == 'sign out') {
          (a.c.read(sessionControllerProvider.notifier) as dynamic).leave();
          await quiet();
        }
        gate.complete();
        await f;
        await quiet();
        final kept = [
          for (final x in await a.store.newest('c1', limit: 100))
            if (x.id == a.enc.sends.single.id) x.body,
        ];
        if (after == 'nothing') {
          expect(kept, [
            'zebrafish forward',
          ], reason: 'the forwarded text was lost');
        } else {
          expect(kept, isEmpty, reason: 'saved after $after');
        }
      });
    }
  }

  for (final after in ['nothing', 'sign out']) {
    test('edit with unreadable stamp, after $after', () async {
      final (a, _) = await setup(true);
      a.chat.holdEdit();
      final m = a.c.read(messagesProvider.notifier);
      final f = m.editMessage(mine(), 'zebrafish edited');
      await until('edit out', () => a.chat.edits.isNotEmpty);
      if (after == 'sign out') {
        (a.c.read(sessionControllerProvider.notifier) as dynamic).leave();
        await quiet();
      }
      a.chat.releaseEdit();
      await f;
      await quiet();
      final kept = [
        for (final x in await a.store.newest('g1', limit: 100))
          if (x.id == 'mine' && x.body == 'zebrafish edited') x.id,
      ];
      if (after == 'nothing') {
        expect(kept, ['mine']);
      } else {
        expect(kept, isEmpty);
      }
    });
  }
}
